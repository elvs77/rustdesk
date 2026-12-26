#!/usr/bin/env python3
"""elvs Techniker-Pruefstelle (Fernwartung 16.2, Kundenliste 16.5).

Prueft den 6-stelligen Authenticator-Code eines Technikers und gibt dem Client ein
zufaelliges Freischalt-Token zurueck. Das Authenticator-Geheimnis verlaesst nie diesen
Server. Gespeichert wird vom Token nur ein SHA-256-Hash.

Nur Python-Standardbibliothek. Laeuft hinter nginx auf 127.0.0.1:21120, Pfad /elvs/techniker/.

Befehle (als root):
  elvs-techniker.py dienst                 Pruefstelle starten (systemd)
  elvs-techniker.py neu NAME               Techniker anlegen (ab dem zweiten nur mit Code des ersten)
  elvs-techniker.py liste                  Techniker und vertrauenswuerdige Computer anzeigen
  elvs-techniker.py entfernen NAME         Techniker samt seinen Computern entfernen
  elvs-techniker.py computer-entfernen ID  einen Computer entfernen (ID aus "liste")
  elvs-techniker.py kunden                 Kunden-Geraete mit Gruppe und Online-Status
  elvs-techniker.py gruppe COMPUTER GRUPPE [NAME]  Geraet einer Gruppe zuordnen
  elvs-techniker.py antwort-schluessel     Antwort-Schluessel anlegen (falls noetig), oeffentlichen Teil zeigen

16.5.2 (A2): Jede Antwort wird mit Ed25519 signiert (Kopfzeile X-Elvs-Signatur) ueber
"elvs-techniker-v1\n" + Aktion + "\n" + Nonce + "\n" + Body. Der private Schluessel liegt nur in
DATEN/antwort-schluessel.pem; der oeffentliche ist fest in den Client gebaut.
"""

import base64
import fcntl
import hashlib
import hmac
import json
import os
import re
import secrets
import shutil
import ssl
import struct
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

DATEN = os.environ.get("ELVS_TECHNIKER_DATEN", "/srv/rustdesk/techniker/daten")
PORT = int(os.environ.get("ELVS_TECHNIKER_PORT", "21120"))
PFAD = "/elvs/techniker/"
# 16.5: Kundenliste nur intern (Heimnetz/VPN ueber den IPsec-Tunnel), nie ueber das oeffentliche nginx
INTERN = os.environ.get("ELVS_TECHNIKER_INTERN", "172.16.74.34:21121")
NUR_INTERN = ("kunden", "gruppe", "notiz", "bericht", "fernfreigabe", "liste")
# 16.7 (Pruefung C1): ueber den internen Zugang (Heimnetz/VPN, TLS mit eigenem Zertifikat) geht
# alles ausser "einlass" (das fragt nur der Kunden-Client, oeffentlich). Oeffentlich gibt es nur
# eine kurze Freischaltung (Kunden-PC); "dauerhaft vertrauen" und Fernfreigabe nur intern.
NICHT_INTERN = ("einlass",)

DAUERHAFT_INAKTIV = 30 * 24 * 3600   # vertrauenswuerdiger Computer faellt nach 30 Tagen ohne Nutzung raus
KURZ_INAKTIV = 30 * 60               # Kunden-PC: Token verfaellt 30 Min. nach der letzten Pruefung
KURZ_HOECHSTENS = 12 * 3600          # Kunden-PC: spaetestens nach 12 Std.
FEHLER_JE_IP = 5                     # falsche Codes je IP in 10 Min.
FEHLER_GESAMT = 30                   # falsche Codes insgesamt in 10 Min.
FEHLER_TAG = 100                     # 16.7 (C3): falsche Codes oeffentlich in 24 Std., danach oeffentlich gesperrt
FEHLER_FENSTER = 600

class _Sperre:
    """16.7 (C7): Thread-Sperre plus Dateisperre, damit Konsole und Dienst sich nicht ueberschreiben."""

    def __init__(self):
        self._t = threading.RLock()
        self._f = None
        self._tiefe = 0

    def __enter__(self):
        self._t.acquire()
        if self._tiefe == 0:
            os.makedirs(DATEN, mode=0o700, exist_ok=True)
            self._f = open(os.path.join(DATEN, ".sperre"), "a")
            fcntl.flock(self._f, fcntl.LOCK_EX)
        self._tiefe += 1
        return self

    def __exit__(self, *a):
        self._tiefe -= 1
        if self._tiefe == 0 and self._f:
            fcntl.flock(self._f, fcntl.LOCK_UN)
            self._f.close()
            self._f = None
        self._t.release()


LOCK = _Sperre()
FEHLER_TAG_LISTE = []  # zeitpunkte falscher Codes (oeffentlich), 24 Std.
FEHLER_INTERN = {}     # 16.7.1: ip -> [zeitpunkte] falscher Codes am internen Zugang
FEHLER_INTERN_JE_IP = 5          # je IP in 10 Min.
FEHLER_INTERN_STUNDE = 20        # insgesamt je Stunde
FEHLER = {}  # ip -> [zeitpunkte]
FERN_GUELTIG = 120                   # Fernfreigabe: so lange darf der Kunden-Client nachfragen
FERN = {}  # (ziel, von, sitzung) -> {"techniker", "bis"}


# --- Speicher -------------------------------------------------------------------------------

def _pfad(name):
    return os.path.join(DATEN, name)


def laden(name):
    try:
        with open(_pfad(name), "r", encoding="utf-8") as f:
            return json.load(f)
    except FileNotFoundError:
        return {}


def speichern(name, daten):
    os.makedirs(DATEN, mode=0o700, exist_ok=True)
    tmp = _pfad(name + ".tmp")
    # 16.7 (C7): nie einem Symlink folgen (Import-Skript laeuft als root)
    try:
        os.unlink(tmp)
    except FileNotFoundError:
        pass
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(daten, f, ensure_ascii=False, indent=1)
    os.replace(tmp, _pfad(name))


# --- Antwort-Signatur (16.5.2, A2) ----------------------------------------------------------

SCHLUESSEL = "antwort-schluessel.pem"


def _signieren(nachricht):
    """Base64-Signatur oder None. Nutzt openssl (pkeyutl -rawin), keine Python-Zusatzpakete."""
    # openssl 3.0 kann -rawin nicht von stdin lesen, daher ueber eine kurze Temp-Datei
    try:
        with tempfile.NamedTemporaryFile() as tmp:
            tmp.write(nachricht)
            tmp.flush()
            r = subprocess.run(["openssl", "pkeyutl", "-sign", "-rawin", "-inkey", _pfad(SCHLUESSEL),
                                "-in", tmp.name], capture_output=True, timeout=5)
    except (OSError, subprocess.SubprocessError) as e:
        sys.stderr.write("Signatur fehlgeschlagen: %r\n" % (e,))
        return None
    if r.returncode != 0 or len(r.stdout) != 64:
        sys.stderr.write("Signatur fehlgeschlagen: %s\n" % r.stderr.decode(errors="replace").strip())
        return None
    return base64.b64encode(r.stdout).decode()


def antwort_nachricht(aktion, nonce, roh):
    return b"elvs-techniker-v1\n" + aktion.encode() + b"\n" + nonce.encode() + b"\n" + roh


def antwort_schluessel():
    pfad = _pfad(SCHLUESSEL)
    if not os.path.exists(pfad):
        os.makedirs(DATEN, mode=0o700, exist_ok=True)
        subprocess.run(["openssl", "genpkey", "-algorithm", "ed25519", "-out", pfad], check=True)
        os.chmod(pfad, 0o600)
        st = os.stat(DATEN)
        os.chown(pfad, st.st_uid, st.st_gid)
        print("Neuer Antwort-Schluessel angelegt:", pfad)
    der = subprocess.run(["openssl", "pkey", "-in", pfad, "-pubout", "-outform", "DER"],
                         capture_output=True, check=True).stdout
    print("Oeffentlicher Schluessel (in den Client bauen):", base64.b64encode(der[-32:]).decode())
    nachricht = antwort_nachricht("test", "0", b"{}")
    print("Probe-Signatur:", "ok" if _signieren(nachricht) else "FEHLER")


# --- TOTP (RFC 6238, SHA-1, 30 s, 6 Stellen) ------------------------------------------------

def totp(geheimnis_b32, schritt):
    key = base64.b32decode(geheimnis_b32.upper() + "=" * (-len(geheimnis_b32) % 8))
    digest = hmac.new(key, struct.pack(">Q", schritt), hashlib.sha1).digest()
    off = digest[-1] & 0x0F
    zahl = (struct.unpack(">I", digest[off:off + 4])[0] & 0x7FFFFFFF) % 1000000
    return "%06d" % zahl


def code_pruefen(tech, code, jetzt=None):
    """Gibt den benutzten Zeitschritt zurueck oder None. Erlaubt +-1 Schritt, keine Wiederholung."""
    if not (isinstance(code, str) and len(code) == 6 and code.isdigit()):
        return None
    schritt = int((jetzt or time.time()) // 30)
    # 16.3.4 (Pruefung A5): kein Schritt in die Zukunft mehr, halbiert die Trefferchance beim Raten
    for s in (schritt - 1, schritt):
        if hmac.compare_digest(totp(tech["geheimnis"], s), code):
            if s <= tech.get("letzter_schritt", -1):
                return None
            return s
    return None


def techniker_zum_code(techniker, code):
    for name, tech in techniker.items():
        s = code_pruefen(tech, code)
        if s is not None:
            tech["letzter_schritt"] = s
            return name
    return None


# --- Geraete --------------------------------------------------------------------------------

def token_hash(token):
    return hashlib.sha256(("elvs-techniker\0" + token).encode()).hexdigest()


def aufraeumen(geraete, jetzt):
    weg = []
    for h, g in geraete.items():
        if g.get("dauerhaft"):
            if jetzt - g.get("zuletzt", 0) > DAUERHAFT_INAKTIV:
                weg.append(h)
        elif jetzt - g.get("zuletzt", 0) > KURZ_INAKTIV or jetzt - g.get("erstellt", 0) > KURZ_HOECHSTENS:
            weg.append(h)
    for h in weg:
        del geraete[h]
    return bool(weg)


def zu_viele_fehler_intern(ip, jetzt):
    """16.7.1 (Nachpruefung): auch am internen Zugang darf niemand Codes durchprobieren."""
    for k in list(FEHLER_INTERN):
        FEHLER_INTERN[k] = [t for t in FEHLER_INTERN[k] if jetzt - t < 3600]
        if not FEHLER_INTERN[k]:
            del FEHLER_INTERN[k]
    je_ip = [t for t in FEHLER_INTERN.get(ip, []) if jetzt - t < FEHLER_FENSTER]
    gesamt = sum(len(v) for v in FEHLER_INTERN.values())
    return len(je_ip) >= FEHLER_INTERN_JE_IP or gesamt >= FEHLER_INTERN_STUNDE


def zu_viele_fehler(ip, jetzt):
    FEHLER_TAG_LISTE[:] = [t for t in FEHLER_TAG_LISTE if jetzt - t < 24 * 3600]
    if len(FEHLER_TAG_LISTE) >= FEHLER_TAG:
        return True
    for k in list(FEHLER):
        FEHLER[k] = [t for t in FEHLER[k] if jetzt - t < FEHLER_FENSTER]
        if not FEHLER[k]:
            del FEHLER[k]
    gesamt = sum(len(v) for v in FEHLER.values())
    return len(FEHLER.get(ip, [])) >= FEHLER_JE_IP or gesamt >= FEHLER_GESAMT


def text(v, laenge):
    return str(v or "").strip()[:laenge]


# --- Kundenliste (16.5, wie die TeamViewer-Geraeteliste) -------------------------------------
# Quelle: elvs-api (Heartbeat der Kunden-Clients), lokal auf 127.0.0.1:21114 mit dessen Token.
# Gruppen und Anzeigenamen liegen hier in gruppen.json, Schluessel ist die Geraete-UUID (bleibt bei
# Neuinstallation gleich), ersatzweise "h:" + Computername. So landet eine neue ID automatisch
# beim richtigen Kunden.

API_URL = os.environ.get("ELVS_API_URL", "http://127.0.0.1:21114/api/elvs/geraete")
ONLINE_SEK = 5 * 60            # zuletzt gemeldet vor hoechstens 5 Min. = online
OHNE_GRUPPE_TAGE = 14          # Geraete ohne Gruppe verschwinden nach 14 Tagen Stille aus der Liste


def _zeit(v):
    if isinstance(v, (int, float)):
        return int(v)
    try:
        return int(datetime.strptime(str(v), "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc).timestamp())
    except ValueError:
        return 0


def api_geraete():
    try:
        with open(_pfad("api-token"), encoding="utf-8") as f:
            token = f.read().strip()
    except FileNotFoundError:
        raise RuntimeError("api-token fehlt")
    req = urllib.request.Request(API_URL, headers={"Authorization": "Bearer " + token, "X-Real-IP": "127.0.0.1"})
    with urllib.request.urlopen(req, timeout=5) as r:
        return json.loads(r.read().decode("utf-8")).get("geraete", [])


def geteilte_uuids(roh):
    """Geraete-Kennungen (UUID), die mehrere Rechner mit verschiedenem Namen melden,
    z. B. nach einem Klon. Solche Rechner werden einzeln gefuehrt (26.12.2026)."""
    namen = {}
    for g in roh:
        u = text(g.get("uuid"), 80)
        h = text(g.get("hostname"), 80).lower()
        if u and h:
            namen.setdefault(u, set()).add(h)
    return {u for u, n in namen.items() if len(n) > 1}


def geraete_schluessel(g, geteilt=frozenset()):
    u = text(g.get("uuid"), 80)
    h = text(g.get("hostname"), 80).lower()
    if u and h and u in geteilt:
        return "u:%s|%s" % (u, h)
    return "u:" + u if u else "h:" + h


def kundenliste(roh, gruppen, jetzt, notizen=None):
    zuordnung = gruppen.get("zuordnung", {})
    notizen = notizen or {}
    zusammen = {}
    geteilt = geteilte_uuids(roh)
    for g in roh:
        if not g.get("id"):
            continue
        k = geraete_schluessel(g, geteilt)
        z = _zeit(g.get("zuletzt"))
        e = zusammen.get(k)
        if e is None or z > e["zuletzt"]:
            alte = (e["ids"] if e else [])
            zusammen[k] = e = {"schluessel": k, "id": str(g["id"]), "zuletzt": z,
                               "computer": text(g.get("hostname"), 80), "benutzer": text(g.get("username"), 60),
                               "os": text(g.get("os"), 80), "version": text(g.get("version"), 20),
                               "elvs_version": text(g.get("elvs_version"), 20),
                               "ids": alte, "erstmals": _zeit(g.get("erstmals"))}
        e["ids"] = sorted(set(e["ids"]) | {str(g["id"])})
        ez = _zeit(g.get("erstmals"))
        if ez and (not e["erstmals"] or ez < e["erstmals"]):
            e["erstmals"] = ez
    geraete = []
    for k, e in zusammen.items():
        z = zuordnung.get(k) or zuordnung.get("h:" + e["computer"].lower()) or {}
        if not z and "|" in k:
            # getrennter Rechner: Gruppe vom frueheren gemeinsamen Eintrag, Name nicht
            z = {"gruppe": (zuordnung.get(k.split("|", 1)[0]) or {}).get("gruppe", "")}
        gruppe = z.get("gruppe") or ""
        if not gruppe and jetzt - e["zuletzt"] > OHNE_GRUPPE_TAGE * 86400:
            continue
        e["gruppe"] = gruppe
        e["name"] = z.get("name") or e["computer"] or e["id"]
        e["online"] = jetzt - e["zuletzt"] <= ONLINE_SEK
        # neu = noch keiner Gruppe zugeordnet und erst in den letzten 7 Tagen aufgetaucht
        e["neu"] = not gruppe and bool(e["erstmals"]) and jetzt - e["erstmals"] <= 7 * 86400
        e["fruehere_ids"] = [i for i in e.pop("ids") if i != e["id"]]
        n = notizen.get(k) or {}
        e["notiz"] = n.get("text", "")
        e["berichte"] = len(n.get("berichte", []))
        geraete.append(e)
    geraete.sort(key=lambda e: (not e["online"], e["gruppe"].lower() or "\uffff", e["name"].lower()))
    namen = sorted({e["gruppe"] for e in geraete if e["gruppe"]} | set(gruppen.get("gruppen", [])), key=str.lower)
    return {"gruppen": namen, "geraete": geraete, "online_minuten": ONLINE_SEK // 60}


def _dauerhaft(daten, jetzt):
    geraete, h, g, geaendert = _eintrag(daten, jetzt)
    if g and g.get("dauerhaft"):
        g["zuletzt"] = jetzt
        speichern("geraete.json", geraete)
        return g
    if geaendert:
        speichern("geraete.json", geraete)
    return None


def kunden(daten, ip):
    """Techniker-Client (dauerhaft freigeschaltet): Kunden-Geraete mit Gruppe und Online-Status."""
    jetzt = int(time.time())
    with LOCK:
        if not _dauerhaft(daten, jetzt):
            return 403, {"ok": False, "fehler": "Nur auf dauerhaft vertrauten Techniker-Computern."}
        gruppen = laden("gruppen.json")
        notizen = laden("notizen.json")
    liste_ = kundenliste(api_geraete(), gruppen, jetzt, notizen)
    return 200, dict(liste_, ok=True)


def gruppe_setzen(daten, ip):
    """Techniker ordnet ein Geraet einer Gruppe zu und/oder gibt ihm einen Anzeigenamen."""
    jetzt = int(time.time())
    k = text(daten.get("schluessel"), 170)
    if not (k.startswith("u:") or k.startswith("h:")) or len(k) < 3:
        return 400, {"ok": False, "fehler": "Geraet fehlt."}
    with LOCK:
        g = _dauerhaft(daten, jetzt)
        if not g:
            return 403, {"ok": False, "fehler": "Nur auf dauerhaft vertrauten Techniker-Computern."}
        gruppen = laden("gruppen.json")
        z = gruppen.setdefault("zuordnung", {}).setdefault(k, {})
        if "gruppe" in daten:
            z["gruppe"] = text(daten.get("gruppe"), 60)
            if z["gruppe"] and z["gruppe"] not in gruppen.setdefault("gruppen", []):
                gruppen["gruppen"].append(z["gruppe"])
        if "name" in daten:
            z["name"] = text(daten.get("name"), 80)
        z["von"], z["am"] = g["techniker"], jetzt
        if not z.get("gruppe") and not z.get("name"):
            del gruppen["zuordnung"][k]
        speichern("gruppen.json", gruppen)
        if "notiz" in daten:  # 16.6
            notizen = laden("notizen.json")
            n = notizen.setdefault(k, {})
            n["text"] = text(daten.get("notiz"), 2000)
            n["von"], n["am"] = g["techniker"], jetzt
            speichern("notizen.json", notizen)
    return 200, {"ok": True}


# --- Notizen und Sitzungsberichte (16.6) ----------------------------------------------------
# notizen.json: {schluessel: {"text", "von", "am", "berichte": [neueste zuletzt]}}
# berichte.jsonl: jede Zeile ein Bericht, fuer die spaetere Abrechnung (nie gekuerzt)

BERICHTE_JE_GERAET = 200


def _geraet_zur_id(rustdesk_id):
    """Schluessel und Anzeigename zur RustDesk-ID (auch alte IDs desselben Geraets)."""
    rid = text(rustdesk_id, 20).replace(" ", "")
    try:
        roh = api_geraete()
    except Exception:
        roh = []
    treffer = [g for g in roh if str(g.get("id")) == rid]
    if not treffer:
        return "id:" + rid, rid
    g = max(treffer, key=lambda g: _zeit(g.get("zuletzt")))
    k = geraete_schluessel(g, geteilte_uuids(roh))
    z = laden("gruppen.json").get("zuordnung", {}).get(k) or {}
    return k, z.get("name") or text(g.get("hostname"), 80) or rid


def _datum(t):
    try:
        from zoneinfo import ZoneInfo
        return datetime.fromtimestamp(t, ZoneInfo("Europe/Berlin")).strftime("%d.%m.%Y %H:%M")
    except Exception:
        return datetime.fromtimestamp(t).strftime("%d.%m.%Y %H:%M")


def notiz(daten, ip):
    """Beim Verbinden: Notiz und letzte Berichte des Geraets."""
    jetzt = int(time.time())
    with LOCK:
        if not _dauerhaft(daten, jetzt):
            return 403, {"ok": False, "fehler": "Nur auf dauerhaft vertrauten Techniker-Computern."}
    k, name = _geraet_zur_id(daten.get("id"))
    with LOCK:
        n = laden("notizen.json").get(k) or {}
    berichte = [dict(b, datum=_datum(b.get("zeit", 0))) for b in reversed(n.get("berichte", [])[-3:])]
    return 200, {"ok": True, "schluessel": k, "name": name, "notiz": n.get("text", ""), "berichte": berichte}


def bericht(daten, ip):
    """Nach der Sitzung: was gemacht wurde, abrechnen ja/nein/rabatt, Dauer."""
    jetzt = int(time.time())
    inhalt = text(daten.get("text"), 2000)
    if not inhalt:
        return 400, {"ok": False, "fehler": "Text fehlt."}
    abrechnung = text(daten.get("abrechnung"), 10)
    if abrechnung not in ("ja", "nein", "rabatt"):
        abrechnung = "ja"
    try:
        minuten = max(0, min(24 * 60, int(daten.get("minuten") or 0)))
    except (TypeError, ValueError):
        minuten = 0
    with LOCK:
        g = _dauerhaft(daten, jetzt)
        if not g:
            return 403, {"ok": False, "fehler": "Nur auf dauerhaft vertrauten Techniker-Computern."}
    k, name = _geraet_zur_id(daten.get("id"))
    b = {"zeit": jetzt, "techniker": g["techniker"], "id": text(daten.get("id"), 20), "text": inhalt,
         "abrechnung": abrechnung, "rabatt": text(daten.get("rabatt"), 40), "minuten": minuten}
    with LOCK:
        notizen = laden("notizen.json")
        n = notizen.setdefault(k, {})
        n["berichte"] = (n.get("berichte", []) + [b])[-BERICHTE_JE_GERAET:]
        speichern("notizen.json", notizen)
        with open(_pfad("berichte.jsonl"), "a", encoding="utf-8") as f:
            f.write(json.dumps(dict(b, schluessel=k, name=name), ensure_ascii=False) + "\n")
        os.chmod(_pfad("berichte.jsonl"), 0o600)
    return 200, {"ok": True}


# --- Anfragen -------------------------------------------------------------------------------

def freischalten(daten, ip):
    jetzt = int(time.time())
    intern = daten.get("_intern") is True
    dauerhaft = bool(daten.get("dauerhaft"))
    # 16.7 (C1): "dauerhaft vertrauen" nur ueber den internen Zugang; vor dem Code pruefen,
    # damit ein Code dabei nicht verbraucht wird.
    if dauerhaft and not intern:
        return 403, {"ok": False, "fehler": "Dauerhaft vertrauen geht nur im eigenen Netz oder ueber VPN."}
    with LOCK:
        if (zu_viele_fehler_intern(ip, jetzt) if intern else zu_viele_fehler(ip, jetzt)):
            return 429, {"ok": False, "fehler": "Zu viele falsche Codes. Bitte spaeter noch einmal versuchen."}
        techniker = laden("techniker.json")
        name = techniker_zum_code(techniker, text(daten.get("code"), 6))
        if not name:
            if intern:
                FEHLER_INTERN.setdefault(ip, []).append(jetzt)
                if sum(len(v) for v in FEHLER_INTERN.values()) == FEHLER_INTERN_STUNDE:
                    _warnung("%d falsche Codes in einer Stunde (intern)" % FEHLER_INTERN_STUNDE)
            else:
                FEHLER.setdefault(ip, []).append(jetzt)
                FEHLER_TAG_LISTE.append(jetzt)
                if len(FEHLER_TAG_LISTE) in (FEHLER_TAG // 2, FEHLER_TAG):
                    _warnung("%d falsche Codes in 24 Std. (oeffentlich)" % len(FEHLER_TAG_LISTE))
            _fern_protokoll("FALSCHER CODE von %s%s (Name %s)" % (
                ip, " intern" if intern else "", text(daten.get("name"), 60).replace("\n", " ")))
            return 403, {"ok": False, "fehler": "Der Code stimmt nicht oder wurde schon benutzt. Bitte den naechsten Code nehmen."}
        speichern("techniker.json", techniker)
        geraete = laden("geraete.json")
        aufraeumen(geraete, jetzt)
        token = secrets.token_urlsafe(32)
        geraete[token_hash(token)] = {
            "techniker": name,
            "name": text(daten.get("name"), 60) or "Computer",
            "geraet": text(daten.get("geraet"), 40),
            "dauerhaft": dauerhaft,
            "erstellt": jetzt,
            "zuletzt": jetzt,
        }
        speichern("geraete.json", geraete)
        return 200, {"ok": True, "token": token, "techniker": name}


def _eintrag(daten, jetzt):
    geraete = laden("geraete.json")
    geaendert = aufraeumen(geraete, jetzt)
    h = token_hash(text(daten.get("token"), 100))
    return geraete, h, geraete.get(h), geaendert


def pruefen(daten, ip):
    jetzt = int(time.time())
    with LOCK:
        geraete, h, g, geaendert = _eintrag(daten, jetzt)
        if not g:
            if geaendert:
                speichern("geraete.json", geraete)
            return 403, {"ok": False, "fehler": "Freischaltung nicht mehr gueltig."}
        g["zuletzt"] = jetzt
        speichern("geraete.json", geraete)
        return 200, {"ok": True, "techniker": g["techniker"], "name": g["name"], "dauerhaft": g["dauerhaft"]}


def liste(daten, ip):
    jetzt = int(time.time())
    with LOCK:
        geraete, h, g, geaendert = _eintrag(daten, jetzt)
        if geaendert:
            speichern("geraete.json", geraete)
        if not g:
            return 403, {"ok": False, "fehler": "Freischaltung nicht mehr gueltig."}
        if not g.get("dauerhaft"):  # 16.7 (C6)
            return 403, {"ok": False, "fehler": "Nur auf dauerhaft vertrauten Techniker-Computern."}
        computer = [
            {"id": k[:12], "name": v["name"], "geraet": v.get("geraet", ""), "zuletzt": v["zuletzt"], "dieser": k == h}
            for k, v in geraete.items()
            if v["techniker"] == g["techniker"] and v.get("dauerhaft")
        ]
        computer.sort(key=lambda c: -c["zuletzt"])
        return 200, {"ok": True, "computer": computer}


def entfernen(daten, ip):
    jetzt = int(time.time())
    with LOCK:
        geraete, h, g, _ = _eintrag(daten, jetzt)
        if not g:
            return 403, {"ok": False, "fehler": "Freischaltung nicht mehr gueltig."}
        ziel = text(daten.get("id"), 12)
        if not ziel:
            treffer = [h]  # sich selbst abmelden geht mit jeder Freischaltung
        else:
            # 16.7 (C6): andere Computer nur intern, nur vom dauerhaften Computer, nur volle 12 Zeichen
            if daten.get("_intern") is not True or not g.get("dauerhaft"):
                return 403, {"ok": False, "fehler": "Nur im eigenen Netz oder ueber VPN."}
            if not re.fullmatch(r"[0-9a-f]{12}", ziel):
                return 400, {"ok": False, "fehler": "Ungueltige Angabe."}
            treffer = [k for k, v in geraete.items() if k.startswith(ziel) and v["techniker"] == g["techniker"]]
        for k in treffer:
            del geraete[k]
        speichern("geraete.json", geraete)
        return 200, {"ok": True, "entfernt": len(treffer)}


def _fern_aufraeumen(jetzt):
    for k in [k for k, v in FERN.items() if v["bis"] < jetzt]:
        del FERN[k]


def _anhaengen(name, zeile):
    try:
        fd = os.open(_pfad(name), os.O_WRONLY | os.O_CREAT | os.O_APPEND | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, "a", encoding="utf-8") as f:
            f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + zeile.replace("\r", " ").replace("\n", " ") + "\n")
    except OSError:
        pass


def _fern_protokoll(zeile):
    _anhaengen("fernfreigaben.log", zeile)


def _warnung(zeile):
    """16.7 (C3): faellt im Selbsttest auf (warnungen.log) und steht im Journal."""
    sys.stderr.write("WARNUNG %s\n" % zeile)
    _anhaengen("warnungen.log", zeile)


def fernfreigabe(daten, ip):
    """Techniker-Client (freigeschaltet) meldet eine neue Verbindung an."""
    jetzt = int(time.time())
    ziel, von, sitzung = text(daten.get("ziel"), 60), text(daten.get("von"), 120), text(daten.get("sitzung"), 64)
    if not ziel or not von or len(sitzung) != 64:
        return 400, {"ok": False, "fehler": "Angaben fehlen."}
    with LOCK:
        geraete, h, g, geaendert = _eintrag(daten, jetzt)
        if not g:
            if geaendert:
                speichern("geraete.json", geraete)
            return 403, {"ok": False, "fehler": "Freischaltung nicht mehr gueltig."}
        # 16.3.4 (Pruefung A4): Fernfreigabe nur von dauerhaft vertrauten Techniker-Computern.
        # Eine kurze Freischaltung auf einem Kunden-PC darf nie andere Kunden oeffnen.
        if not g.get("dauerhaft"):
            _fern_protokoll("ABGELEHNT (kein dauerhafter Computer) %s (%s) fuer %s" % (g["techniker"], g["name"], ziel))
            return 403, {"ok": False, "fehler": "Fernfreigabe nur von dauerhaft vertrauten Computern."}
        g["zuletzt"] = jetzt
        speichern("geraete.json", geraete)
        _fern_aufraeumen(jetzt)
        FERN[(ziel, von, sitzung)] = {"techniker": g["techniker"], "bis": jetzt + FERN_GUELTIG}
    _fern_protokoll("angefordert von %s (%s, %s) fuer %s" % (g["techniker"], g["name"], von, ziel))
    return 200, {"ok": True}


def einlass(daten, ip):
    """Kunden-Client fragt vor dem Akzeptieren-Dialog nach. Jede Freigabe gilt nur einmal."""
    jetzt = int(time.time())
    schluessel = (text(daten.get("ziel"), 60), text(daten.get("von"), 120), text(daten.get("sitzung"), 64))
    with LOCK:
        _fern_aufraeumen(jetzt)
        f = FERN.pop(schluessel, None)
    if not f:
        return 200, {"ok": False}
    _fern_protokoll("Einlass fuer %s bei %s (%s)" % (schluessel[1], schluessel[0], f["techniker"]))
    return 200, {"ok": True, "techniker": f["techniker"]}


AKTIONEN = {"freischalten": freischalten, "pruefen": pruefen, "liste": liste, "entfernen": entfernen,
            "fernfreigabe": fernfreigabe, "einlass": einlass,
            "kunden": kunden, "gruppe": gruppe_setzen, "notiz": notiz, "bericht": bericht}


class Handler(BaseHTTPRequestHandler):
    server_version = "elvs-techniker"
    sys_version = ""
    timeout = 10  # 16.7 (C7): keine endlos offenen Verbindungen

    def log_message(self, fmt, *args):
        sys.stderr.write("%s %s\n" % (self.headers.get("X-Real-IP", "-"), fmt % args))

    def antwort(self, code, daten):
        roh = json.dumps(daten, ensure_ascii=False).encode()
        signatur = _signieren(antwort_nachricht(getattr(self, "aktion", ""), getattr(self, "nonce", ""), roh))
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(roh)))
        self.send_header("Cache-Control", "no-store")
        if signatur:
            self.send_header("X-Elvs-Signatur", signatur)
        self.end_headers()
        self.wfile.write(roh)

    def do_GET(self):
        if self.path.rstrip("/") == PFAD.rstrip("/"):
            return self.antwort(200, {"ok": True, "dienst": "elvs-techniker"})
        if self.path == PFAD + "intern-ca.pem":  # oeffentliches Zertifikat, kein Geheimnis
            try:
                with open(_pfad(INTERN_CA), "rb") as f:
                    roh = f.read()
            except OSError:
                return self.antwort(404, {"ok": False})
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(roh)))
            self.end_headers()
            self.wfile.write(roh)
            return
        self.antwort(404, {"ok": False})

    def do_POST(self):
        self.aktion, self.nonce = "", ""
        aktion = self.path[len(PFAD):].strip("/") if self.path.startswith(PFAD) else ""
        f = AKTIONEN.get(aktion)
        if not f:
            return self.antwort(404, {"ok": False})
        intern = getattr(self, "intern", False)
        if aktion in NUR_INTERN and not intern:
            return self.antwort(403, {"ok": False, "fehler": "Nur im eigenen Netz oder ueber VPN."})
        try:
            laenge = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            laenge = 0
        if laenge <= 0 or laenge > 16384:
            return self.antwort(400, {"ok": False})
        try:
            daten = json.loads(self.rfile.read(laenge).decode("utf-8"))
            if not isinstance(daten, dict):
                raise ValueError
        except (ValueError, UnicodeDecodeError):
            return self.antwort(400, {"ok": False})
        self.aktion = aktion
        nonce = daten.get("nonce")
        # 16.7 (C7): nur die Form, die der Client schickt
        self.nonce = nonce if isinstance(nonce, str) and re.fullmatch(r"[0-9a-f]{32}", nonce) else ""
        daten.pop("_intern", None)
        if intern:
            daten["_intern"] = True
        # nur nginx (oeffentlich) setzt X-Real-IP; am internen Zugang zaehlt die echte Adresse
        ip = self.client_address[0] if intern else (self.headers.get("X-Real-IP") or self.client_address[0])
        try:
            code, inhalt = f(daten, ip)
        except Exception as e:  # nie Details nach aussen
            sys.stderr.write("Fehler bei %s: %r\n" % (aktion, e))
            code, inhalt = 500, {"ok": False, "fehler": "Interner Fehler"}
        self.antwort(code, inhalt)


class InternHandler(Handler):
    intern = True

    def handle(self):
        # TLS-Handshake erst hier (im eigenen Thread, mit Zeitgrenze); Fehler nur kurz melden
        try:
            super().handle()
        except (ssl.SSLError, OSError) as e:
            sys.stderr.write("intern: Verbindung von %s abgebrochen (%s)\n" % (self.client_address[0], type(e).__name__))

    def do_GET(self):
        self.antwort(404, {"ok": False})

    def do_POST(self):
        aktion = self.path[len(PFAD):].strip("/") if self.path.startswith(PFAD) else ""
        if aktion not in AKTIONEN or aktion in NICHT_INTERN:
            return self.antwort(404, {"ok": False})
        super().do_POST()


def intern_starten():
    if not INTERN:
        return
    host, _, port = INTERN.rpartition(":")
    # 16.7 (C2): nur noch TLS mit eigenem Zertifikat, das der Client fest kennt
    if not (os.path.exists(_pfad(INTERN_ZERT)) and os.path.exists(_pfad(INTERN_SCHLUESSEL))):
        sys.stderr.write("Interner Zugang nicht gestartet: Zertifikat fehlt (intern-zertifikat)\n")
        return
    try:
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.minimum_version = ssl.TLSVersion.TLSv1_2
        ctx.load_cert_chain(_pfad(INTERN_ZERT), _pfad(INTERN_SCHLUESSEL))
        srv = ThreadingHTTPServer((host, int(port)), InternHandler)
        srv.socket = ctx.wrap_socket(srv.socket, server_side=True, do_handshake_on_connect=False)
    except (OSError, ValueError, ssl.SSLError) as e:
        sys.stderr.write("Interner Zugang %s nicht gestartet: %r\n" % (INTERN, e))
        return
    threading.Thread(target=srv.serve_forever, daemon=True).start()


INTERN_ZERT = "intern-zertifikat.pem"
INTERN_SCHLUESSEL = "intern-schluessel.pem"
INTERN_CA = "intern-ca.pem"


def intern_zertifikat():
    """Eigene kleine CA (Schluessel wird danach geloescht) und Server-Zertifikat fuer die interne IP."""
    if os.path.exists(_pfad(INTERN_CA)):
        print("Zertifikat gibt es schon. Zum Erneuern erst intern-*.pem loeschen.")
    else:
        ip = INTERN.rpartition(":")[0]
        with tempfile.TemporaryDirectory() as d:
            ca_key, csr, ext = os.path.join(d, "ca.key"), os.path.join(d, "s.csr"), os.path.join(d, "ext")
            r = lambda *a: subprocess.run(list(a), check=True, capture_output=True)
            r("openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", ca_key)
            r("openssl", "req", "-x509", "-new", "-key", ca_key, "-sha256", "-days", "3650",
              "-subj", "/CN=elvs Fernwartung intern CA", "-addext", "basicConstraints=critical,CA:TRUE",
              "-addext", "keyUsage=critical,keyCertSign", "-out", _pfad(INTERN_CA))
            r("openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", _pfad(INTERN_SCHLUESSEL))
            os.chmod(_pfad(INTERN_SCHLUESSEL), 0o600)
            r("openssl", "req", "-new", "-key", _pfad(INTERN_SCHLUESSEL), "-subj", "/CN=%s" % ip, "-out", csr)
            with open(ext, "w") as f:
                f.write("basicConstraints=CA:FALSE\nkeyUsage=critical,digitalSignature\n"
                        "extendedKeyUsage=serverAuth\nsubjectAltName=IP:%s\n" % ip)
            r("openssl", "x509", "-req", "-in", csr, "-CA", _pfad(INTERN_CA), "-CAkey", ca_key,
              "-CAcreateserial", "-days", "3650", "-sha256", "-extfile", ext, "-out", _pfad(INTERN_ZERT))
        st = os.stat(DATEN)
        for n in (INTERN_CA, INTERN_ZERT, INTERN_SCHLUESSEL):
            os.chown(_pfad(n), st.st_uid, st.st_gid)
        print("Angelegt. Der CA-Schluessel ist geloescht, neue Zertifikate kann niemand ausstellen.")
    with open(_pfad(INTERN_CA), "rb") as f:
        print("CA-Pruefsumme (sha256):", hashlib.sha256(f.read()).hexdigest()[:16])


# --- Befehle --------------------------------------------------------------------------------

def neu(name):
    name = name.strip()
    if not name:
        sys.exit("Name fehlt.")
    techniker = laden("techniker.json")
    if name in techniker:
        sys.exit("Den Techniker %s gibt es schon." % name)
    if techniker:
        erster = next(n for n, t in techniker.items() if t.get("erster")) if any(
            t.get("erster") for t in techniker.values()) else next(iter(techniker))
        code = input("Aktuellen Code von %s eingeben: " % erster).strip()
        s = code_pruefen(techniker[erster], code)
        if s is None:
            sys.exit("Code falsch. Nichts angelegt.")
        techniker[erster]["letzter_schritt"] = s
    geheimnis = base64.b32encode(secrets.token_bytes(20)).decode().rstrip("=")
    techniker[name] = {"geheimnis": geheimnis, "erster": not techniker, "angelegt": int(time.time())}
    uri = "otpauth://totp/elvs%%20Fernwartung:%s?secret=%s&issuer=elvs%%20Fernwartung&digits=6&period=30" % (
        name.replace(" ", "%20"), geheimnis)
    print("\nIn der Authenticator-App neues Konto hinzufuegen:\n")
    if shutil.which("qrencode"):
        subprocess.run(["qrencode", "-t", "ansiutf8", uri])
    else:
        print("(Fuer einen QR-Code vorher: apt install qrencode)")
    print("Oder Schluessel von Hand eingeben (zeitbasiert, 6 Stellen):")
    print("  Konto:     elvs Fernwartung (%s)" % name)
    print("  Schluessel: " + " ".join(geheimnis[i:i + 4] for i in range(0, len(geheimnis), 4)))
    code = input("\nZur Probe den Code aus der App eingeben: ").strip()
    s = code_pruefen(techniker[name], code)
    if s is None:
        sys.exit("Code passt nicht. Nichts gespeichert, bitte noch einmal.")
    techniker[name]["letzter_schritt"] = s
    with LOCK:  # 16.7 (C7): frisch lesen, nur die eigenen Aenderungen dazu
        aktuell = laden("techniker.json")
        if name in aktuell:
            sys.exit("Den Techniker %s gibt es inzwischen schon." % name)
        for n, t in techniker.items():
            if n in aktuell and "letzter_schritt" in t:
                aktuell[n]["letzter_schritt"] = max(aktuell[n].get("letzter_schritt", 0), t["letzter_schritt"])
        aktuell[name] = techniker[name]
        speichern("techniker.json", aktuell)
    print("Techniker %s angelegt." % name)


def zeige_liste():
    techniker = laden("techniker.json")
    geraete = laden("geraete.json")
    if aufraeumen(geraete, int(time.time())):
        speichern("geraete.json", geraete)
    if not techniker:
        print("Noch kein Techniker angelegt.")
    for name, t in techniker.items():
        print("%s%s" % (name, " (erster)" if t.get("erster") else ""))
        for h, g in sorted(geraete.items(), key=lambda x: -x[1]["zuletzt"]):
            if g["techniker"] == name:
                print("   %s  %-30s %-12s %s  %s" % (
                    h[:12], g["name"], g.get("geraet", ""), "dauerhaft" if g["dauerhaft"] else "Kunden-PC",
                    time.strftime("%d.%m.%Y %H:%M", time.localtime(g["zuletzt"]))))


def entferne_techniker(name):
    with LOCK:
        _entferne_techniker(name)


def _entferne_techniker(name):
    techniker = laden("techniker.json")
    if name not in techniker:
        sys.exit("Unbekannt: %s" % name)
    del techniker[name]
    geraete = {h: g for h, g in laden("geraete.json").items() if g["techniker"] != name}
    speichern("techniker.json", techniker)
    speichern("geraete.json", geraete)
    print("Entfernt: %s" % name)


def entferne_computer(ziel):
    with LOCK:
        _entferne_computer(ziel)


def _entferne_computer(ziel):
    geraete = laden("geraete.json")
    treffer = [h for h in geraete if ziel and h.startswith(ziel)]
    for h in treffer:
        del geraete[h]
    speichern("geraete.json", geraete)
    print("Entfernt: %d" % len(treffer))


def cli_kunden():
    l = kundenliste(api_geraete(), laden("gruppen.json"), int(time.time()))
    for e in l["geraete"]:
        print("%-7s%-4s %-18s %-24s %-12s %s %s" % ("online" if e["online"] else "-", "NEU" if e["neu"] else "", e["gruppe"] or "(ohne)",
              e["name"][:24], e["id"], time.strftime("%d.%m. %H:%M", time.localtime(e["zuletzt"])),
              ("frueher " + ",".join(e["fruehere_ids"])) if e["fruehere_ids"] else ""))
    print("%d Geraete, %d online" % (len(l["geraete"]), sum(e["online"] for e in l["geraete"])))


def cli_gruppe(computer, gruppe, name=None):
    """Zuordnung per Computername (ohne UUID-Kenntnis), z. B. fuer den ersten Import."""
    roh = api_geraete()
    with LOCK:
        _cli_gruppe(roh, computer, gruppe, name)


def _cli_gruppe(roh, computer, gruppe, name):
    gruppen = laden("gruppen.json")
    geteilt = geteilte_uuids(roh)
    treffer = {geraete_schluessel(g, geteilt) for g in roh if text(g.get("hostname"), 80).lower() == computer.lower()}
    if not treffer:
        treffer = {"h:" + computer.lower()}
    for k in treffer:
        z = gruppen.setdefault("zuordnung", {}).setdefault(k, {})
        z["gruppe"] = gruppe
        if name:
            z["name"] = name
        z["von"], z["am"] = "Konsole", int(time.time())
    if gruppe not in gruppen.setdefault("gruppen", []):
        gruppen["gruppen"].append(gruppe)
    speichern("gruppen.json", gruppen)
    print("%s -> %s (%d Eintrag/Eintraege)" % (computer, gruppe, len(treffer)))


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return
    befehl = argv[1]
    if befehl == "dienst":
        os.makedirs(DATEN, mode=0o700, exist_ok=True)
        intern_starten()
        ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
    elif befehl == "neu" and len(argv) > 2:
        neu(" ".join(argv[2:]))
    elif befehl == "liste":
        zeige_liste()
    elif befehl == "entfernen" and len(argv) > 2:
        entferne_techniker(" ".join(argv[2:]))
    elif befehl == "kunden":
        cli_kunden()
    elif befehl == "gruppe" and len(argv) > 3:
        cli_gruppe(argv[2], argv[3], " ".join(argv[4:]) or None)
    elif befehl == "intern-zertifikat":
        intern_zertifikat()
    elif befehl == "antwort-schluessel":
        antwort_schluessel()
    elif befehl == "computer-entfernen" and len(argv) > 2:
        entferne_computer(argv[2])
    else:
        print(__doc__)


if __name__ == "__main__":
    main(sys.argv)

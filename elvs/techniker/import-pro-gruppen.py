#!/usr/bin/env python3
"""Einmaliger Import: Geraetegruppen aus der alten RustDesk-Pro-Datenbank in gruppen.json
der Techniker-Pruefstelle. Vorhandene Zuordnungen bleiben unangetastet.
Aufruf (root): ELVS_TECHNIKER_DATEN=/srv/rustdesk/techniker/daten import-pro-gruppen.py [--schreiben]"""
import importlib.util, json, sqlite3, sys, time

PRO_DB = "/opt/rustdesk/data/db.sqlite3"
spec = importlib.util.spec_from_file_location("et", "/srv/rustdesk/techniker/elvs-techniker.py")
et = importlib.util.module_from_spec(spec)
spec.loader.exec_module(et)

con = sqlite3.connect("file:%s?mode=ro" % PRO_DB, uri=True)
grp = {g: n for g, n in con.execute("select guid, name from grp")}
pro = []
for pid, uuid, info, grp_id, note in con.execute("select id, uuid, info, grp, note from peer"):
    name = grp.get(grp_id) or ""
    if not name or name == "Default":
        continue
    try:
        host = (json.loads(info or "{}").get("device_name") or json.loads(info or "{}").get("hostname") or "")
    except ValueError:
        host = ""
    if isinstance(uuid, bytes):
        uuid = uuid.decode("utf-8", "replace")
    pro.append({"id": str(pid), "uuid": (uuid or "").strip(), "host": host.strip().lower(),
                "gruppe": name, "notiz": (note or "").strip()})

roh = et.api_geraete()
nach_uuid, nach_id, nach_host = {}, {}, {}
for g in roh:
    k = et.geraete_schluessel(g)
    if g.get("uuid"):
        nach_uuid[str(g["uuid"]).strip()] = k
    nach_id[str(g.get("id"))] = k
    nach_host.setdefault(str(g.get("hostname") or "").strip().lower(), set()).add(k)

gruppen = et.laden("gruppen.json")
zu = gruppen.setdefault("zuordnung", {})
liste = gruppen.setdefault("gruppen", [])
neu, schon, ohne = 0, 0, []
for p in pro:
    if p["gruppe"] not in liste:
        liste.append(p["gruppe"])
    k = nach_uuid.get(p["uuid"]) or nach_id.get(p["id"])
    if not k and p["host"] and len(nach_host.get(p["host"], ())) == 1:
        k = next(iter(nach_host[p["host"]]))
    if not k and p["uuid"]:
        # noch nicht im neuen Client gesehen: vormerken, damit es beim ersten Melden gleich passt
        k = "u:" + et.text(p["uuid"], 80)
        ohne.append("%s %s %s" % (p["id"], p["host"] or "-", p["gruppe"]))
    if not k:
        continue
    if zu.get(k, {}).get("gruppe"):
        schon += 1
        continue
    z = zu.setdefault(k, {})
    z["gruppe"] = p["gruppe"]
    if p["host"] and not z.get("name") and " - " in p["host"]:
        z["name"] = p["host"].title()
    z["von"], z["am"] = "Import Pro", int(time.time())
    neu += 1

print("Pro-Geraete mit Gruppe: %d, neu zugeordnet: %d, schon zugeordnet: %d, vorgemerkt (noch nicht gemeldet): %d"
      % (len(pro), neu, schon, len(ohne)))
print("Gruppen:", ", ".join(sorted(liste, key=str.lower)))
for z in ohne[:40]:
    print("  vorgemerkt:", z)
if "--schreiben" in sys.argv:
    et.speichern("gruppen.json", gruppen)
    import os, pwd
    u = pwd.getpwnam("elvs-techniker")
    os.lchown(et._pfad("gruppen.json"), u.pw_uid, u.pw_gid)
    print("gespeichert")
else:
    print("Probelauf, nichts gespeichert (mit --schreiben speichern)")

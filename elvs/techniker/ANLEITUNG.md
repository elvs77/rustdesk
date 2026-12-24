# elvs Techniker-Prüfstelle (Stand 16.8.1)

Der Client zeigt ohne Freischaltung nur die Kundenansicht (Logo, ID, Passwort, „Bereit“).
Der Techniker schaltet ihn unter **Einstellungen → Allgemein → Techniker-Modus** frei, mit dem
6-stelligen Code seiner Authenticator-App. Den Code prüft diese Prüfstelle auf unserem Server. Das
Authenticator-Geheimnis bleibt auf dem Server; der Client bekommt nur ein Zufalls-Token, auf
dem Server liegt davon nur ein SHA-256-Hash.

- **Dauerhaft** (Haken „Diesem Computer dauerhaft vertrauen“, nur eigene Rechner, ab 16.7 nur im
  eigenen Netz oder über VPN): bleibt freigeschaltet und steht in der Liste „Vertrauenswürdige Computer“. Fällt nach 30 Tagen
  ohne Nutzung heraus.
- **Kunden-PC** (ohne Haken): endet 10 Minuten nach der letzten Aktivität im Client-Fenster,
  spätestens nach 12 Stunden. Die laufende Fernwartung wird dadurch nicht getrennt.
- **Während einer Fernwartungs-Sitzung** (ab 16.2.1): Solange eine angenommene Sitzung läuft und
  bis 10 Minuten danach, sind die Einstellungen des Clients vollständig offen – ohne Code. Der
  Technikbereich (Eingabefeld, Kundenliste) bleibt verdeckt, bis der Haken gesetzt wird.
- Falscher Code: wenige Versuche, dann Sperre (aus dem Internet und im eigenen Netz). Jeder Code gilt nur einmal.
- Ab 16.5.2 unterschreibt die Prüfstelle jede Antwort digital (Ed25519). Der Client kennt nur den öffentlichen
  Schlüssel und verwirft jede Antwort, deren Unterschrift nicht passt.
- Keine Backup-Codes (Entscheidung 21.11.2026).

## Einrichten auf dem Server (einmalig)

1. Ordner `elvs/techniker` (diese drei Dateien) auf den Server kopieren, z. B. nach `/root/techniker`.
2. Als root: `cd /root/techniker && bash installieren.sh`
   - legt den Systembenutzer `elvs-techniker` und den Dienst `elvs-techniker` an (Port 127.0.0.1:21120),
   - trägt in `/etc/nginx/sites-available/rustdesk.conf` den Pfad `/elvs/techniker/` ein
     (Sicherung `rustdesk.conf.vor-techniker-<Zeit>`; schlägt `nginx -t` fehl, wird zurückgestellt),
   - prüft `https://support.elvs.it/elvs/techniker/`.
3. Ersten Techniker anlegen: `elvs-techniker neu Elvis` – QR-Code mit der Authenticator-App
   scannen (für den QR-Code vorher `apt install qrencode`, sonst Schlüssel abtippen) und zur
   Probe einen Code eingeben.

## Betrieb

| Aufgabe | Befehl |
| --- | --- |
| Status | `systemctl status elvs-techniker` · `journalctl -u elvs-techniker -n 50` |
| Techniker und Computer anzeigen | `elvs-techniker liste` |
| Kundenliste anzeigen | `elvs-techniker kunden` |
| Gerät einer Gruppe zuordnen | `elvs-techniker gruppe RECHNERNAME GRUPPE [ANZEIGENAME]` |
| Neuer Techniker (braucht den Code des ersten Technikers) | `elvs-techniker neu NAME` |
| Techniker entfernen | `elvs-techniker entfernen NAME` |
| Einen Computer entfernen | `elvs-techniker computer-entfernen ID` (ID aus `liste`) |
| Daten | `/srv/rustdesk/techniker/daten/` – der ganze Ordner gehört in die Sicherung (Techniker, Geräte, Gruppen, Notizen, Berichte, Schlüssel und Zertifikate der Prüfstelle) |

## Zurück

`systemctl disable --now elvs-techniker`, in nginx die Sicherung `rustdesk.conf.vor-techniker-*`
zurückkopieren, `nginx -t && systemctl reload nginx`. Ohne Prüfstelle lässt sich der Client nicht
freischalten (Kundenansicht bleibt); bereits dauerhaft freigeschaltete Rechner bleiben frei, solange
der Server nicht antwortet.

## Fernfreigabe (ab 16.3)

Für Wartungen, bei denen niemand am Kunden-Rechner sitzt (z. B. nach Ladenschluss).

- Ist der Techniker-Modus auf dem Techniker-Rechner freigeschaltet, meldet der Client jede neue
  Verbindung an der Prüfstelle an (`fernfreigabe`: Ziel-ID, eigene ID, Hash der Sitzungs-ID).
- Der Kunden-Client fragt vor dem „Akzeptieren“-Fenster bei der Prüfstelle nach (`einlass`).
  Passt alles, lässt er die Verbindung ohne Klick herein. Jede Freigabe gilt nur einmal und nur
  2 Minuten. Die Sitzungs-ID kennen nur die beiden Clients (verschlüsselte Verbindung).
- Der Kunde sieht das Verbindungsfenster trotzdem und kann mit „Trennen“ beenden.
- Ohne freigeschalteten Techniker-Modus bleibt alles wie bisher (Kunde muss akzeptieren).
- Protokoll auf dem Server: `/srv/rustdesk/techniker/daten/fernfreigaben.log`.

Voraussetzung: Kunden-Client ab 16.3 und die neue `elvs-techniker.py` auf dem Server. Ab 16.7 nimmt die
Prüfstelle Fernfreigaben nur noch aus dem eigenen Netz oder über VPN an.

Server aktualisieren (als root auf dem Server):

    install -m 0755 /root/techniker/elvs-techniker.py /srv/rustdesk/techniker/elvs-techniker.py
    systemctl restart elvs-techniker
    systemctl status elvs-techniker --no-pager

## Interner Zugang (ab 16.7)

Dauerhaftes Vertrauen, Fernfreigabe, Kundenliste, Notizen und Berichte gehen nur über einen eigenen,
internen Zugang der Prüfstelle, der nur im eigenen Netz oder über VPN erreichbar ist. Dieser Zugang
spricht nur HTTPS mit einem Zertifikat unserer eigenen Zertifizierungsstelle; der Client kennt deren
öffentliches Zertifikat fest und lehnt jede andere Gegenstelle ab. Den privaten Schlüssel der
Zertifizierungsstelle gibt es nach dem Ausstellen nicht mehr.

Aus dem Internet erreichbar bleibt nur, was der Kunden-Client braucht: die Freischaltung für einen
Kunden-PC und die Abfrage, ob eine Fernfreigabe vorliegt.

Neu einrichten (einmalig, als root):

    elvs-techniker antwort-schluessel     # Schlüssel für die Unterschrift der Antworten
    elvs-techniker intern-zertifikat      # Zertifizierungsstelle und Zertifikat für den internen Zugang

Die dabei angezeigten öffentlichen Werte müssen zu denen im Client passen (`src/elvs_signed.rs`).
Ändern sie sich, braucht es eine neue Client-Version.

## Änderungen

Was sich in welcher Version geändert hat, steht in [`../AENDERUNGEN.md`](../AENDERUNGEN.md).

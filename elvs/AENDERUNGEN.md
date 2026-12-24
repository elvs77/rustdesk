# Änderungen – elvs IT-Support (Fernwartungs-Client)

Hier steht für jede Version, was sich geändert hat, in einfachen Worten. Die Einzelheiten stehen in der
Commit-Historie des Branches `elvs`. Diese Datei ist öffentlich: Sie beschreibt, **was** der Client tut, enthält
aber keine Zugangsdaten, keine Schlüssel, keine Kundendaten und keine Namen von Kunden oder Geräten.

Für den Text eines Releases nimmt der Build automatisch den Abschnitt der jeweiligen Version aus dieser Datei.
Jede neue Version bekommt deshalb hier zuerst ihren Abschnitt (Überschrift `## <Version>`).

## 16.8.1

- Übernimmt eine Sicherheitskorrektur von RustDesk: Auch Verbindungen über den TCP-Ausweichweg (Proxy) bestehen jetzt
  auf einer gesicherten Verbindung, wenn der Server das verlangt. Den Fehler hatten wir RustDesk gemeldet, RustDesk
  hat ihn behoben und sich bedankt.

## 16.8

- Auf RustDesk 1.5.4 aktualisiert. Damit kommen alle Fehlerbehebungen und Sicherheitskorrekturen von RustDesk seit
  1.5.1 mit, unter anderem aktuelleres rustls (TLS) und bessere Aufräumarbeiten beim Beenden einer Sitzung.
- Alle elvs-Anpassungen sind unverändert erhalten. Die Build-Nummer beginnt mit der neuen RustDesk-Version wieder
  bei 1 (Release `elvs-1.5.4-<Build>`).

## 16.7.1

- Nach einem Verbindungsabbruch (zum Beispiel beim Neustart nach Updates) kann sich der Techniker 10 statt 15 Minuten
  lang ohne neue Freigabe wieder verbinden. Das reicht für übliche Neustarts und verkürzt das Zeitfenster.

## 16.7 – Sicherheitsupdate

Ergebnis einer vollständigen Sicherheitsprüfung von Client und Prüfstelle (zwei Durchgänge).

- „Diesem Computer dauerhaft vertrauen“, die Fernfreigabe (Zugriff ohne Klick) und die Kundenliste gehen nur noch
  aus dem eigenen Netz oder über VPN. Aus dem Internet lehnt die Prüfstelle diese Anfragen ab.
- Der interne Zugang zur Prüfstelle läuft nur noch verschlüsselt über HTTPS mit einem eigenen, im Client fest
  eingebauten Zertifikat. Fremde oder gefälschte Gegenstellen werden abgewiesen.
- Bremsen gegen das Durchprobieren von Codes, auch im eigenen Netz.
- Das Setup übernimmt beim Umzug von älteren Clients nur noch die Geräte-ID, keine weiteren Einstellungen oder
  Geheimnisse.
- Das Aufräumen alter Fernwartungs-Clients läuft ohne Zwischendatei; sein Protokoll liegt nur noch im geschützten
  Bereich des Systemdienstes.
- Der Kunden-Client fragt die Prüfstelle nur begrenzt oft an (Schutz vor Überlastung).

## 16.6

- Eigene Notiz je Gerät in der Kundenliste (zum Beispiel „Drucker hängt oft“). Beim Verbinden erscheint die Notiz
  kurz als Hinweis, zusammen mit den letzten Einsätzen.
- Beim Beenden einer Sitzung fragt der Client nach einem kurzen Bericht: was gemacht wurde und ob es abgerechnet
  wird. Notizen und Berichte liegen nur auf unserem eigenen Server, nur im eigenen Netz oder über VPN erreichbar.

## 16.5.4

- Die Konto-Seite und die Notiz-Funktionen von RustDesk, die ein kostenpflichtiges Pro-Konto brauchen, sind am
  Desktop ausgeblendet. Wir nutzen kein Pro-Konto mehr.

## 16.5.3

- Das Einmalpasswort ist beim Kunden immer sichtbar und lässt sich jederzeit erneuern, auch wenn vorher eine
  Einstellung es abgeschaltet hatte. So kann ein Kunde den Zugang jederzeit selbst ungültig machen.

## 16.5.2

- Alle Anfragen an die Techniker-Prüfstelle laufen nur noch über strenges HTTPS. Zusätzlich unterschreibt die
  Prüfstelle jede Antwort digital (Ed25519); der Client prüft die Unterschrift mit dem fest eingebauten öffentlichen
  Schlüssel und verwirft jede Antwort, die nicht passt.

## 16.5.1

- Kundenliste als aufklappbare Gruppen mit kompakten Zeilen und Betriebssystem-Symbol.
- Favoriten und Adressbuch sind ausgeblendet (ersetzt durch die Kundenliste).

## 16.5

- Neuer Reiter „Kunden“ im Techniker-Modus: Liste der Geräte mit Gruppen, online/offline und Hinweis auf neue Geräte.
  Nur im eigenen Netz oder über VPN sichtbar.
- Alte Fernwartungs-Clients werden auch im laufenden Betrieb aufgeräumt, nicht nur beim Setup.

## 16.4 bis 16.4.4

- Das Programm heißt jetzt überall „Elvs IT-Support“ (Programmordner, Programmdatei, Dienst).
- Beim Umstieg von RustDesk oder älteren elvs-Versionen bleibt die Geräte-ID erhalten; die Liste der letzten
  Verbindungen wird mitgenommen.
- Der Reiter einer Verbindung zeigt Rechnername und ID gut lesbar.
- Neues elvs-Logo für Programm, Symbolleiste, Setup und Mac.

## 16.3 bis 16.3.4

- Fernfreigabe: Wartung ohne Klick beim Kunden, wenn der Techniker auf einem freigeschalteten Rechner sitzt. Jede
  Freigabe gilt nur einmal und nur kurz. Der Kunde sieht die Verbindung trotzdem, sieht den Namen des Technikers und
  kann jederzeit trennen.
- Setup-Härtungen aus einer Sicherheitsprüfung; Übernahme der ID auch von Clients mit eigenem Programmnamen.

## 16.2 bis 16.2.8

- Techniker-Modus: Ohne Freischaltung zeigt der Client nur die Kundenansicht (Logo, ID, Passwort). Freigeschaltet
  wird mit einem Code aus der Authenticator-App des Technikers; das Geheimnis dafür bleibt auf dem Server.
- Während einer laufenden Sitzung sind die Einstellungen für den Techniker offen.
- Setup auf Deutsch oder Englisch je nach Windows-Sprache; fremde Fernwartungs-Clients werden beim Setup entfernt.
- Der von RustDesk signierte Fernwartungs-Drucker wird nicht mehr mitgeliefert.

## 16.1

- Eigene Versionsnummer (16, 16.1, 16.2 …) statt 1.5.1.x. Das Setup ersetzt jede ältere Version sauber, es steht
  nur ein Eintrag in der Programmliste. Die Geräte-ID bleibt beim Wechsel erhalten.

## Builds 1 bis 15 (November 2026)

- Eigener Server fest eingestellt, eigenes Branding.
- Verbindung immer in die Windows-Sitzung, in der der Kunde angemeldet ist; optional „Unauffällig verbinden“.
- Ausweichverbindung über Port 443 (WebSocket), wenn die üblichen Ports gesperrt sind.
- Datenschutzmodus (schwarzer Bildschirm beim Kunden) dauerhaft aus: Der Kunde sieht immer, was passiert.
- Automatisches Update abgeschaltet; der Client weist nur auf neue Versionen hin.
- Deutsches Setup, eigene Lizenz- und Datenschutzseite, eigene „Über“-Seite mit RustDesk-Hinweis.

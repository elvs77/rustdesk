# Was ist neu? elvs IT-Support (Fernwartung)

Hier steht für jede Version, was sich geändert hat. Wir schreiben es so, dass man es auch ohne Technikwissen versteht.

Ein Wort vorweg: Bei unserem Programm kann jeder nachlesen, wie es gebaut ist. Das ist bei sogenannter
Open-Source-Software so gewollt und schafft Vertrauen. Passwörter, Zugänge und alles über unsere Kunden stehen hier
aber nicht. Die liegen nur bei uns, auf unserem eigenen Server.

(Hinweis für uns: Der Text unter jeder neuen Version auf GitHub wird automatisch aus dieser Datei genommen.)

## 16.8.3

- War auf Ihrem Computer von früher noch ein festes Passwort für die Fernwartung eingestellt, löscht das Programm es
  jetzt einmalig. Danach kommt damit niemand mehr auf Ihren Computer.
- Für Sie ändert sich sonst nichts: Sie nennen uns wie gewohnt das Einmalpasswort oder klicken auf „Akzeptieren“.

## 16.8.2

- Wenn wir uns mit Ihrem Computer verbinden, sehen wir oben gleich, welche Version des Programms bei Ihnen läuft. Ist sie
  älter, ist sie orange markiert. Aktualisiert wird trotzdem nichts von selbst: Das machen wir, wenn wir bei Ihnen sind.
- Auch in unserer Kundenliste steht hinter jedem Computer die Version.
- Computer, die aus derselben Windows-Kopie stammen, erscheinen in unserer Kundenliste jetzt einzeln und nicht mehr als einer.

## 16.8.1

- Wir hatten RustDesk, den Hersteller des Programms, auf den wir aufbauen, auf eine Sicherheitslücke hingewiesen.
  RustDesk hat sie behoben und sich bei uns bedankt. Diese Korrektur ist jetzt auch in unserem Programm drin.

## 16.8

- Unser Programm baut jetzt auf der neuesten Version von RustDesk (1.5.4) auf. Damit sind alle Verbesserungen und
  Sicherheitskorrekturen von RustDesk der letzten Wochen mit dabei.
- Für Sie ändert sich sonst nichts. Alles, was Sie von uns kennen, funktioniert wie vorher.

## 16.7.1

- Wenn Ihr Computer während einer Wartung neu startet, zum Beispiel nach einem Update, können wir uns danach
  10 Minuten lang wieder verbinden, ohne dass Sie erneut zustimmen müssen. Vorher waren es 15 Minuten. Die kürzere
  Zeit reicht für einen normalen Neustart und ist sicherer.

## 16.7 Sicherheitsupdate

Wir haben das ganze Programm noch einmal gründlich auf Sicherheit geprüft und dabei einiges strenger gemacht.

- Einige Dinge gehen nur noch, wenn wir im eigenen Büronetz sitzen oder von unterwegs über eine geschützte Leitung ins Büro
  verbunden sind (das nennt man VPN): einen Computer dauerhaft als vertrauenswürdig markieren, eine Wartung ohne Ihren Klick freigeben
  und unsere Kundenliste anzeigen. Von irgendwo aus dem Internet geht das nicht.
- Unser Programm spricht nur noch mit unserem echten Server. Gibt sich jemand anderes als unser Server aus, merkt es
  das Programm und bricht ab.
- Wer versucht, einen Freischaltcode zu erraten, wird nach wenigen Versuchen gesperrt.
- Beim Umstieg von einer älteren Fernwartung übernimmt die Installation nur noch die Nummer Ihres Computers und sonst nichts.

## 16.6

- Wir können uns zu jedem Computer eine kurze Notiz machen, zum Beispiel „Drucker hängt oft“. Wenn wir uns verbinden,
  sehen wir die Notiz und was wir zuletzt gemacht haben. So müssen Sie uns nicht jedes Mal alles neu erzählen.
- Nach einer Wartung schreiben wir kurz auf, was wir gemacht haben. Diese Notizen und Berichte liegen nur bei uns und
  sind von außen nicht erreichbar.

## 16.5.4

- Eine Seite für ein Benutzerkonto, die wir nicht brauchen, ist verschwunden. Das Programm ist dadurch aufgeräumter.

## 16.5.3

- Das Einmalpasswort ist immer zu sehen und Sie können es jederzeit erneuern. Damit haben Sie es selbst in der Hand:
  Ein neues Passwort, und niemand mit dem alten kommt mehr auf Ihren Computer.

## 16.5.2

- Die Freischaltung für uns Techniker ist noch sicherer geworden. Jede Antwort unseres Servers trägt jetzt eine Art
  digitales Siegel, ähnlich wie ein Stempel auf einem Brief. Das Programm prüft das Siegel und ignoriert alles, was nicht echt von uns kommt.

## 16.5.1

- Unsere Kundenliste ist übersichtlicher: nach Gruppen sortiert, zum Aufklappen, mit kleinem Symbol für Windows oder Mac.

## 16.5

- Neu für uns Techniker: eine Liste aller betreuten Computer, sortiert nach Kunden, mit Anzeige, ob ein Computer gerade
  erreichbar ist. Diese Liste sehen wir nur im Büro oder über unsere geschützte Leitung ins Büro.
- Reste alter Fernwartungsprogramme räumt das Programm jetzt auch nachträglich weg, nicht nur bei der Installation.

## 16.4 bis 16.4.4

- Das Programm heißt jetzt überall „Elvs IT-Support“.
- Wer vorher RustDesk oder eine ältere Version von uns hatte, behält seine gewohnte Nummer. Sie müssen uns also keine
  neue Nummer durchgeben.
- In unserer Ansicht steht der Name Ihres Computers jetzt gut lesbar neben der Nummer.
- Neues elvs-Logo.

## 16.3 bis 16.3.4

- Wartung ohne Ihren Klick: Wenn wir eine Wartung vereinbart haben, zum Beispiel abends nach Ladenschluss, können wir
  uns verbinden, ohne dass jemand am Computer sitzen muss. Das geht nur von unseren eigenen, freigeschalteten
  Computern aus. Sie sehen trotzdem, wer verbunden ist, und können jederzeit trennen.
- Die Installation ist an mehreren Stellen sicherer geworden, damit sich niemand dabei einschleichen kann.

## 16.2 bis 16.2.8

- Wer das Programm öffnet, sieht nur das Nötigste: Logo, Nummer und Passwort. Alles Weitere ist für uns Techniker
  gesperrt und lässt sich nur mit einem Code von unserem Handy freischalten.
- Die Installation spricht Deutsch oder Englisch, je nachdem, wie Ihr Windows eingestellt ist.
- Andere Fernwartungsprogramme werden bei der Installation entfernt, damit nur noch eines auf dem Computer ist.

## 16.1

- Eigene Versionsnummern (16, 16.1, 16.2 und so weiter). Eine neue Version ersetzt die alte sauber, in der
  Programmliste steht immer nur ein Eintrag. Ihre Nummer bleibt beim Update gleich.

## Die ersten Versionen (November 2026)

- Das Programm verbindet sich nur mit unserem eigenen Server.
- Wir landen immer dort, wo Sie gerade angemeldet sind, und sehen, was Sie sehen.
- Klappt die Verbindung über die üblichen Wege nicht, versucht es das Programm über einen zweiten Weg, der fast immer
  offen ist.
- Ihr Bildschirm wird während einer Wartung nie schwarz geschaltet. Sie sehen immer, was wir tun.
- Das Programm installiert nichts von selbst. Es zeigt nur an, wenn es eine neue Version gibt.
- Installation auf Deutsch, mit eigener Seite zu Lizenz und Datenschutz.

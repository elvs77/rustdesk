// elvs (16.8.2): Version des Kunden-Rechners anzeigen, aeltere farbig markieren.
// Aktualisiert wird nichts von allein, das macht der Techniker vor Ort.

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../models/platform_model.dart';
import 'shared_state.dart';

class ElvsPeerVersion {
  final String text;
  final bool alt;
  final String hinweis;
  const ElvsPeerVersion(this.text, this.alt, this.hinweis);
}

List<int> _teile(String v) => RegExp(r'\d+')
    .allMatches(v.trim().split(' ').first)
    .map((m) => int.parse(m.group(0)!))
    .toList();

/// Kleiner als 0, wenn a aelter ist als b.
int elvsVersionVergleich(String a, String b) {
  final x = _teile(a), y = _teile(b);
  for (var i = 0; i < x.length || i < y.length; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}

/// elvsVersion: z. B. "16.8.2" (ab 16.8.2 vom Kunden-Rechner gemeldet),
/// rustdeskVersion: z. B. "1.5.4" (melden alle Rechner).
ElvsPeerVersion? elvsPeerVersion(String elvsVersion, String rustdeskVersion) {
  final e = elvsVersion.trim();
  if (e.isNotEmpty) {
    final eigen = bind.mainGetElvsVersionSync();
    final alt = _teile(eigen).length > 1 &&
        _teile(eigen).first >= 16 &&
        elvsVersionVergleich(e, eigen) < 0;
    return ElvsPeerVersion(
        e,
        alt,
        alt
            ? 'Version $e, älter als Ihre Version $eigen. Bei Gelegenheit vor Ort aktualisieren.'
            : 'Version $e');
  }
  final r = rustdeskVersion.trim();
  if (r.isEmpty) return null;
  return ElvsPeerVersion(
      'alt ($r)',
      true,
      'Ältere Version (vor 16.8.2, RustDesk $r). Die genaue Version meldet erst 16.8.2. Bei Gelegenheit vor Ort aktualisieren.');
}

Widget elvsVersionChip(ElvsPeerVersion v, {double fontSize = 10}) {
  return Tooltip(
    message: v.hinweis,
    child: Container(
      margin: const EdgeInsets.only(left: 5),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
      decoration: BoxDecoration(
          color: v.alt ? Colors.orange.shade700 : Colors.grey.withOpacity(0.25),
          borderRadius: BorderRadius.circular(3)),
      child: Text(v.text,
          style: TextStyle(
              fontSize: fontSize, color: v.alt ? Colors.white : null)),
    ),
  );
}

const _kOpt = 'elvsVersion';

/// Vom Modell gesetzt, sobald die Daten des Kunden-Rechners da sind.
void elvsSetzePeerVersion(String peerId, String elvsVersion, String rustdesk) {
  PeerStringOption.init(peerId, _kOpt, () => '$elvsVersion|$rustdesk');
}

/// Fuer den Reiter einer Verbindung.
Widget elvsVersionReiter(String peerId) {
  final tag = PeerStringOption.tag(peerId, _kOpt);
  if (!Get.isRegistered<RxString>(tag: tag)) {
    Get.put<RxString>(RxString(''), tag: tag);
  }
  final wert = Get.find<RxString>(tag: tag);
  return Obx(() {
    final s = wert.value.split('|');
    final v = elvsPeerVersion(s[0], s.length > 1 ? s[1] : '');
    return v == null ? const SizedBox.shrink() : elvsVersionChip(v);
  });
}

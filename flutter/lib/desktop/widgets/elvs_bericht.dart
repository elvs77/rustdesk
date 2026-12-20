// elvs (16.6): Notizen ohne Pro-Konto, gespeichert auf dem eigenen Server (ovhvm25, nur intern).
//
// * beim Verbinden: hat das Gerät eine Notiz, wird sie dem Techniker kurz gezeigt;
// * beim Beenden: kurzer Bericht (was wurde gemacht, abrechnen / nicht / Rabatt, Dauer).
//
// Nur im Techniker-Modus. Ohne Verbindung zum Server (kein VPN) wird nichts gezeigt und das
// Schließen nie blockiert.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../common.dart';
import '../../models/model.dart';
import '../../models/platform_model.dart';
import 'elvs_tech.dart';

class ElvsBericht {
  static final Map<String, DateTime> _start = {};
  static final Set<String> _erledigt = {};

  static String _k(FFI ffi) => ffi.sessionId.toString();

  static Future<Map<String, dynamic>> _anfrage(String key) async {
    try {
      final roh = await bind
          .mainGetCommon(key: key)
          .timeout(const Duration(seconds: 15));
      final v = jsonDecode(roh);
      if (v is Map<String, dynamic>) return v;
    } catch (_) {}
    return {'ok': false};
  }

  /// Aus initState der Fernsteuerung: Startzeit merken, Notiz zeigen.
  static void beiStart(FFI ffi, String peerId) {
    if (!isDesktop || ElvsTech.customerView()) return;
    () async {
      for (var i = 0; i < 120 && !ffi.ffiModel.pi.isSet.isTrue; i++) {
        await Future.delayed(const Duration(milliseconds: 500));
      }
      if (!ffi.ffiModel.pi.isSet.isTrue) return;
      _start[_k(ffi)] = DateTime.now();
      final r = await _anfrage('elvs-tech-notiz-holen:$peerId');
      final notiz = (r['notiz'] ?? '').toString().trim();
      final berichte = (r['berichte'] is List) ? r['berichte'] as List : [];
      if (r['ok'] != true || (notiz.isEmpty && berichte.isEmpty)) return;
      await Future.delayed(const Duration(seconds: 2));
      _zeigeNotiz(ffi, (r['name'] ?? peerId).toString(), notiz, berichte);
    }();
  }

  static void _zeigeNotiz(FFI ffi, String name, String notiz, List berichte) {
    Timer? zu;
    ffi.dialogManager.show(tag: '${ffi.sessionId}-elvs-notiz',
        (setState, close, context) {
      zu ??= Timer(const Duration(seconds: 30), () => close());
      final letzte = berichte.take(3).map((b) {
        final m = b is Map ? b : {};
        return '${m['datum'] ?? ''} ${m['techniker'] ?? ''}: ${m['text'] ?? ''}';
      }).toList();
      return CustomAlertDialog(
        title: Text('Notiz zu $name'),
        content: SizedBox(
          width: 380,
          child: SelectionArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (notiz.isNotEmpty) Text(notiz),
                if (letzte.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('Letzte Berichte',
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  for (final l in letzte)
                    Text(l, style: const TextStyle(fontSize: 12)),
                ],
              ],
            ),
          ),
        ),
        actions: [dialogButton('OK', onPressed: close)],
        onSubmit: close,
        onCancel: close,
      );
    });
  }

  /// Bericht nach der Sitzung fällig? Nur im Techniker-Modus, nur nach einer echten
  /// Verbindung, nur einmal je Sitzung.
  static bool faellig(FFI ffi, bool closedByControlling, String? type) {
    if (!isDesktop || ElvsTech.customerView()) return false;
    final k = _k(ffi);
    if (_erledigt.contains(k) || !_start.containsKey(k)) return false;
    if (closedByControlling &&
        !bind.willSessionCloseCloseSession(sessionId: ffi.sessionId)) {
      return false;
    }
    return true;
  }

  /// Rückgabe wie beim Original: true = Schließen abgebrochen.
  static Future<bool> dialog(FFI ffi, bool closedByControlling,
      {String? type, String? title, String? text}) async {
    final k = _k(ffi);
    final minuten = DateTime.now()
        .difference(_start[k] ?? DateTime.now())
        .inMinutes
        .clamp(1, 24 * 60);
    final was = TextEditingController();
    final dauer = TextEditingController(text: '$minuten');
    final rabatt = TextEditingController();
    String abrechnung = 'ja';
    bool speichert = false;
    String fehler = '';
    ffi.dialogManager.dismissAll();

    final res = await ffi.dialogManager.show<bool>((setState, close, context) {
      Future<void> speichern() async {
        if (speichert) return;
        final t = was.text.trim();
        if (t.isEmpty) {
          _erledigt.add(k);
          close(false);
          return;
        }
        setState(() {
          speichert = true;
          fehler = '';
        });
        final r = await _anfrage('elvs-tech-bericht:${jsonEncode({
              'id': ffi.id,
              'text': t,
              'abrechnung': abrechnung,
              'rabatt': rabatt.text.trim(),
              'minuten': int.tryParse(dauer.text.trim()) ?? minuten,
            })}');
        if (r['ok'] == true) {
          _erledigt.add(k);
          close(false);
        } else {
          setState(() {
            speichert = false;
            fehler = (r['fehler'] ?? 'Nicht gespeichert').toString();
          });
        }
      }

      void ohne() {
        _erledigt.add(k);
        close(false);
      }

      Widget wahl(String wert, String label) => InkWell(
            onTap: () => setState(() => abrechnung = wert),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Radio<String>(
                value: wert,
                groupValue: abrechnung,
                onChanged: (v) => setState(() => abrechnung = v ?? 'ja'),
              ),
              Text(label),
            ]),
          );

      return CustomAlertDialog(
        title: const Text('Bericht zur Sitzung'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (closedByControlling)
                const Text('Verbindung beenden?')
              else
                SelectionArea(
                    child: msgboxContent(type ?? '', title ?? '', text ?? '')),
              const SizedBox(height: 12),
              TextField(
                controller: was,
                autofocus: true,
                minLines: 3,
                maxLines: 6,
                maxLength: 2000,
                decoration: const InputDecoration(
                  labelText: 'Was wurde gemacht?',
                  border: OutlineInputBorder(),
                ),
              ),
              Wrap(children: [
                wahl('ja', 'Abrechnen'),
                wahl('nein', 'Nicht abrechnen'),
                wahl('rabatt', 'Mit Rabatt'),
              ]),
              Row(children: [
                SizedBox(
                  width: 110,
                  child: TextField(
                    controller: dauer,
                    decoration:
                        const InputDecoration(labelText: 'Dauer (Min.)'),
                  ),
                ),
                const SizedBox(width: 16),
                if (abrechnung == 'rabatt')
                  Expanded(
                    child: TextField(
                      controller: rabatt,
                      decoration: const InputDecoration(
                          labelText: 'Rabatt (z. B. 50 % oder 20 €)'),
                    ),
                  ),
              ]),
              if (fehler.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(fehler, style: const TextStyle(color: Colors.red)),
              ],
            ],
          ),
        ),
        actions: [
          if (type == 'relay-hint' || type == 'relay-hint2')
            dialogButton('Retry', onPressed: speichert ? null : () {
              close(true);
              ffi.ffiModel.reconnect(ffi.dialogManager, ffi.sessionId, false);
            }),
          if (type == 'relay-hint2')
            dialogButton('Connect via relay', onPressed: speichert ? null : () {
              close(true);
              ffi.ffiModel.reconnect(ffi.dialogManager, ffi.sessionId, true);
            }),
          if (closedByControlling)
            dialogButton('Abbrechen',
                onPressed: speichert ? null : () => close(true),
                isOutline: true),
          dialogButton('Ohne Bericht',
              onPressed: speichert ? null : ohne, isOutline: true),
          dialogButton('Speichern', onPressed: speichert ? null : speichern),
        ],
        onCancel: closedByControlling ? () => close(true) : ohne,
      );
    });
    return res == true;
  }
}

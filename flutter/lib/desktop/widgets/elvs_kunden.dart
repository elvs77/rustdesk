// elvs (16.5): Kundenliste im Techniker-Modus (wie die Geraeteliste bei TeamViewer).
// Die Daten kommen vom eigenen Server (Techniker-Pruefstelle, Aktion "kunden"):
// jedes Kunden-Geraet mit Gruppe, Online-Status, aktueller und frueheren IDs.
// Nur auf dauerhaft vertrauten Techniker-Computern, ohne zweite Anmeldung.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../common.dart';
import '../../consts.dart';
import '../../common/formatter/id_formatter.dart';
import '../../models/platform_model.dart';
import '../../common/elvs_version.dart';

class ElvsKundenView extends StatefulWidget {
  const ElvsKundenView({Key? key}) : super(key: key);

  @override
  State<ElvsKundenView> createState() => _ElvsKundenViewState();
}

class _ElvsKundenViewState extends State<ElvsKundenView> {
  List<Map<String, dynamic>> _geraete = [];
  List<String> _gruppen = [];
  String? _fehler;
  bool _laedt = false;
  String _suche = '';
  Timer? _timer;
  final _sucheCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _laden();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _laden());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _sucheCtrl.dispose();
    super.dispose();
  }

  Future<void> _laden() async {
    if (_laedt) return;
    if (mounted) setState(() => _laedt = true);
    String roh = '';
    try {
      roh = await bind.mainGetCommon(key: 'elvs-tech-kunden');
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _laedt = false;
      try {
        final v = jsonDecode(roh);
        if (v is Map && v['ok'] == true) {
          _fehler = null;
          _geraete = ((v['geraete'] as List?) ?? [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
          _gruppen = ((v['gruppen'] as List?) ?? [])
              .map((e) => e.toString())
              .toList();
        } else if (v is Map) {
          _fehler = (v['fehler'] ?? 'Abgelehnt').toString();
        } else {
          _fehler = 'Keine Antwort vom Server';
        }
      } catch (_) {
        _fehler = 'Keine Antwort vom Server';
      }
    });
  }

  bool _passt(Map<String, dynamic> g) {
    if (_suche.isEmpty) return true;
    final s = _suche.toLowerCase();
    for (final k in ['name', 'computer', 'gruppe', 'benutzer', 'id']) {
      if ((g[k] ?? '').toString().toLowerCase().contains(s)) return true;
    }
    final frueher = (g['fruehere_ids'] as List?) ?? [];
    return frueher.any((e) => e.toString().contains(s));
  }

  String _zuletzt(Map<String, dynamic> g) {
    final t = g['zuletzt'];
    if (t is! num || t <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(t.toInt() * 1000);
    final diff = DateTime.now().difference(d);
    if (diff.inMinutes < 60) return 'vor ${diff.inMinutes} Min.';
    if (diff.inHours < 24) return 'vor ${diff.inHours} Std.';
    String zwei(int n) => n.toString().padLeft(2, '0');
    return '${zwei(d.day)}.${zwei(d.month)}.${d.year} ${zwei(d.hour)}:${zwei(d.minute)}';
  }

  Future<void> _verbinden(Map<String, dynamic> g) async {
    final id = (g['id'] ?? '').toString();
    if (id.isEmpty) return;
    await connect(context, id);
  }

  Future<void> _bearbeiten(Map<String, dynamic> g) async {
    final gruppe = TextEditingController(text: (g['gruppe'] ?? '').toString());
    final name = TextEditingController(text: (g['name'] ?? '').toString());
    final notiz = TextEditingController(text: (g['notiz'] ?? '').toString());
    String? fehler;
    var busy = false;
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setState2) {
        Future<void> speichern() async {
          setState2(() {
            busy = true;
            fehler = null;
          });
          final body = jsonEncode({
            'schluessel': g['schluessel'],
            'gruppe': gruppe.text.trim(),
            'name': name.text.trim(),
            'notiz': notiz.text.trim(),
          });
          String roh = '';
          try {
            roh = await bind.mainGetCommon(key: 'elvs-tech-gruppe:$body');
          } catch (_) {}
          bool ok = false;
          try {
            final v = jsonDecode(roh);
            ok = v is Map && v['ok'] == true;
            if (!ok && v is Map) fehler = (v['fehler'] ?? 'Abgelehnt').toString();
          } catch (_) {
            fehler = 'Keine Antwort vom Server';
          }
          if (ok) {
            if (ctx.mounted) Navigator.of(ctx).pop();
            _laden();
            return;
          }
          setState2(() => busy = false);
        }

        return AlertDialog(
          title: Text('Gerät ${(g['computer'] ?? '').toString()}'),
          content: SingleChildScrollView(
            child: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Gruppe (Kunde):'),
                TextField(controller: gruppe, maxLength: 60),
                if (_gruppen.isNotEmpty)
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: _gruppen
                        .map((n) => ActionChip(
                              label: Text(n),
                              onPressed: () => setState2(() => gruppe.text = n),
                            ))
                        .toList(),
                  ),
                const SizedBox(height: 8),
                const Text('Anzeigename:'),
                TextField(controller: name, maxLength: 80),
                const SizedBox(height: 8),
                const Text('Notiz (wird beim Verbinden angezeigt):'),
                TextField(
                    controller: notiz, minLines: 2, maxLines: 5, maxLength: 2000),
                if (fehler != null)
                  Text(fehler!, style: const TextStyle(color: Colors.red)),
              ],
            ),
          ),
          ),
          actions: [
            TextButton(
                onPressed: busy ? null : () => Navigator.of(ctx).pop(),
                child: const Text('Abbrechen')),
            ElevatedButton(
                onPressed: busy ? null : speichern,
                child: Text(busy ? 'Wird gespeichert …' : 'Speichern')),
          ],
        );
      }),
    );
  }

  String _plattform(Map<String, dynamic> g) {
    final os = (g['os'] ?? '').toString().toLowerCase();
    if (os.contains('mac') || os.contains('darwin')) return kPeerPlatformMacOS;
    if (os.contains('android')) return kPeerPlatformAndroid;
    if (os.contains('linux')) return kPeerPlatformLinux;
    return kPeerPlatformWindows;
  }

  Widget _zeile(Map<String, dynamic> g) {
    final online = g['online'] == true;
    final neu = g['neu'] == true;
    final name = (g['name'] ?? '').toString();
    final ver = elvsPeerVersion((g['elvs_version'] ?? '').toString(),
        (g['version'] ?? '').toString());
    final computer = (g['computer'] ?? '').toString();
    final benutzer = (g['benutzer'] ?? '').toString();
    final frueher = ((g['fruehere_ids'] as List?) ?? []).map((e) => e.toString());
    final unter = <String>[
      formatID((g['id'] ?? '').toString()),
      if (computer.isNotEmpty && computer.toLowerCase() != name.toLowerCase())
        computer,
      if (benutzer.isNotEmpty) benutzer,
      if (!online) _zuletzt(g),
      if (frueher.isNotEmpty) 'früher ${frueher.map(formatID).join(', ')}',
    ].where((e) => e.isNotEmpty).join('  ·  ');
    final grau = Theme.of(context).hintColor;
    return InkWell(
      onDoubleTap: () => _verbinden(g),
      onSecondaryTap: () => _bearbeiten(g),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Row(children: [
          Opacity(
            opacity: online ? 1 : 0.45,
            child: getPlatformImage(_plattform(g), size: 18),
          ),
          const SizedBox(width: 6),
          Icon(Icons.circle,
              size: 8, color: online ? Colors.green : Colors.grey.shade400),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(children: [
                  Flexible(
                    child: Text(name,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight:
                                online ? FontWeight.w600 : FontWeight.normal,
                            color: online ? null : grau)),
                  ),
                  if ((g['notiz'] ?? '').toString().trim().isNotEmpty)
                    Tooltip(
                      message: (g['notiz'] ?? '').toString(),
                      child: Padding(
                        padding: const EdgeInsets.only(left: 5),
                        child: Icon(Icons.sticky_note_2_outlined,
                            size: 14, color: Colors.amber.shade800),
                      ),
                    ),
                  if (ver != null) elvsVersionChip(ver, fontSize: 9),
                  if (neu)
                    Container(
                      margin: const EdgeInsets.only(left: 5),
                      padding:
                          const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
                      decoration: BoxDecoration(
                          color: Colors.orange,
                          borderRadius: BorderRadius.circular(3)),
                      child: const Text('NEU',
                          style: TextStyle(color: Colors.white, fontSize: 9)),
                    ),
                ]),
                Text(unter,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: grau)),
              ],
            ),
          ),
          InkWell(
            onTap: () => _bearbeiten(g),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(Icons.edit, size: 15, color: grau),
            ),
          ),
          InkWell(
            onTap: () => _verbinden(g),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(Icons.arrow_forward, size: 15, color: grau),
            ),
          ),
        ]),
      ),
    );
  }

  // Aufgeklappte Gruppen; '\u0000ohne' = ohne Gruppe
  final Set<String> _offen = {};
  static const _ohne = '\u0000ohne';

  Widget _gruppeKopf(String key, String titel, int online, int gesamt) {
    final offen = _offen.contains(key) || _suche.isNotEmpty;
    return InkWell(
      onTap: () => setState(() {
        if (!_offen.remove(key)) _offen.add(key);
      }),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
        child: Row(children: [
          Icon(offen ? Icons.arrow_drop_down : Icons.arrow_right, size: 20),
          Expanded(
            child: Text(titel,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ),
          Text(online > 0 ? '$online/$gesamt online' : '$gesamt',
              style: TextStyle(
                  fontSize: 11,
                  color: online > 0
                      ? Colors.green
                      : Theme.of(context).hintColor)),
          const SizedBox(width: 6),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final namen = <String>{
      ..._gruppen,
      ..._geraete
          .map((g) => (g['gruppe'] ?? '').toString())
          .where((e) => e.isNotEmpty)
    }.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final sichtbar = _geraete.where(_passt).toList();
    List<Map<String, dynamic>> inGruppe(String k) {
      final l = sichtbar
          .where((g) => (g['gruppe'] ?? '').toString() == k)
          .toList();
      l.sort((a, b) {
        final ao = a['online'] == true ? 0 : 1;
        final bo = b['online'] == true ? 0 : 1;
        if (ao != bo) return ao - bo;
        return (a['name'] ?? '')
            .toString()
            .toLowerCase()
            .compareTo((b['name'] ?? '').toString().toLowerCase());
      });
      return l;
    }

    final inhalt = <Widget>[];
    void gruppe(String key, String titel, List<Map<String, dynamic>> l) {
      if (l.isEmpty && (_suche.isNotEmpty || key == _ohne)) return;
      final online = l.where((g) => g['online'] == true).length;
      inhalt.add(_gruppeKopf(key, titel, online, l.length));
      if (_offen.contains(key) || _suche.isNotEmpty) {
        inhalt.addAll(l.map((g) => Padding(
              padding: const EdgeInsets.only(left: 14),
              child: _zeile(g),
            )));
      }
    }

    for (final n in namen) {
      gruppe(n, n, inGruppe(n));
    }
    gruppe(_ohne, 'Ohne Gruppe', inGruppe(''));
    final alleOnline = _geraete.where((g) => g['online'] == true).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          SizedBox(
            width: 190,
            height: 28,
            child: TextField(
              controller: _sucheCtrl,
              style: const TextStyle(fontSize: 12),
              decoration: const InputDecoration(
                isDense: true,
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                prefixIcon: Icon(Icons.search, size: 15),
                prefixIconConstraints:
                    BoxConstraints(minWidth: 24, minHeight: 20),
                hintText: 'Suchen',
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => setState(() => _suche = v.trim()),
            ),
          ),
          const Spacer(),
          Text('$alleOnline online von ${_geraete.length}',
              style: TextStyle(
                  fontSize: 12, color: Theme.of(context).hintColor)),
          IconButton(
            tooltip: 'Aktualisieren',
            iconSize: 16,
            visualDensity: VisualDensity.compact,
            icon: _laedt
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh),
            onPressed: _laden,
          ),
        ]),
        if (_fehler != null)
          Padding(
            padding: const EdgeInsets.all(6),
            child: Text(_fehler!, style: const TextStyle(color: Colors.red)),
          ),
        Expanded(
          child: ListView(children: [
            ...inhalt,
            if (inhalt.isEmpty && _fehler == null && !_laedt)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text('Keine Geräte gefunden.'),
              ),
          ]),
        ),
      ],
    );
  }
}

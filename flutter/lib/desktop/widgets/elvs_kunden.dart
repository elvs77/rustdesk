// elvs (16.5): Kundenliste im Techniker-Modus (wie die Geraeteliste bei TeamViewer).
// Die Daten kommen vom eigenen Server (Techniker-Pruefstelle, Aktion "kunden"):
// jedes Kunden-Geraet mit Gruppe, Online-Status, aktueller und frueheren IDs.
// Nur auf dauerhaft vertrauten Techniker-Computern, ohne zweite Anmeldung.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../common.dart';
import '../../common/formatter/id_formatter.dart';
import '../../models/platform_model.dart';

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
          content: SizedBox(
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
                if (fehler != null)
                  Text(fehler!, style: const TextStyle(color: Colors.red)),
              ],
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

  Widget _zeile(Map<String, dynamic> g) {
    final online = g['online'] == true;
    final neu = g['neu'] == true;
    final name = (g['name'] ?? '').toString();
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
    return GestureDetector(
      onDoubleTap: () => _verbinden(g),
      onSecondaryTap: () => _bearbeiten(g),
      child: ListTile(
        dense: true,
        leading: Icon(Icons.circle,
            size: 12, color: online ? Colors.green : Colors.grey),
        title: Row(children: [
          Flexible(
            child: Text(name,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontWeight: online ? FontWeight.w600 : FontWeight.normal)),
          ),
          if (neu)
            Container(
              margin: const EdgeInsets.only(left: 6),
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                  color: Colors.orange, borderRadius: BorderRadius.circular(3)),
              child: const Text('NEU',
                  style: TextStyle(color: Colors.white, fontSize: 10)),
            ),
        ]),
        subtitle: Text(unter, overflow: TextOverflow.ellipsis),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            tooltip: 'Gruppe und Name',
            icon: const Icon(Icons.edit, size: 18),
            onPressed: () => _bearbeiten(g),
          ),
          IconButton(
            tooltip: 'Verbinden',
            icon: const Icon(Icons.arrow_forward, size: 18),
            onPressed: () => _verbinden(g),
          ),
        ]),
      ),
    );
  }

  List<Widget> _abschnitt(String titel, List<Map<String, dynamic>> liste) {
    if (liste.isEmpty) return [];
    final out = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
        child: Text('$titel (${liste.length})',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
      ),
    ];
    final nachGruppe = <String, List<Map<String, dynamic>>>{};
    for (final g in liste) {
      final k = (g['gruppe'] ?? '').toString();
      nachGruppe.putIfAbsent(k, () => []).add(g);
    }
    final schluessel = nachGruppe.keys.toList()
      ..sort((a, b) {
        if (a.isEmpty) return 1;
        if (b.isEmpty) return -1;
        return a.toLowerCase().compareTo(b.toLowerCase());
      });
    for (final k in schluessel) {
      out.add(Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 8, 2),
        child: Text(k.isEmpty ? 'Ohne Gruppe' : k,
            style: TextStyle(
                fontWeight: FontWeight.w600,
                color: Theme.of(context).hintColor)),
      ));
      out.addAll(nachGruppe[k]!.map(_zeile));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final sichtbar = _geraete.where(_passt).toList();
    final online = sichtbar.where((g) => g['online'] == true).toList();
    final offline = sichtbar.where((g) => g['online'] != true).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Expanded(
            child: TextField(
              controller: _sucheCtrl,
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search, size: 18),
                hintText: 'Suchen (Name, Gruppe, ID, Benutzer)',
              ),
              onChanged: (v) => setState(() => _suche = v.trim()),
            ),
          ),
          const SizedBox(width: 8),
          Text('${_geraete.where((g) => g['online'] == true).length} online'
              ' von ${_geraete.length}'),
          IconButton(
            tooltip: 'Aktualisieren',
            icon: _laedt
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh, size: 18),
            onPressed: _laden,
          ),
        ]),
        if (_fehler != null)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(_fehler!, style: const TextStyle(color: Colors.red)),
          ),
        Expanded(
          child: ListView(
            children: [
              ..._abschnitt('Online', online),
              ..._abschnitt('Offline', offline),
              if (sichtbar.isEmpty && _fehler == null && !_laedt)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Keine Geräte gefunden.'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

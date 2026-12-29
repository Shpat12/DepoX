import 'dart:isolate';
import 'dart:typed_data';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/dates.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/people.dart';
import '../core/session.dart';
import '../core/table.dart';
import '../files.dart';
import '../ui.dart';
import 'import.dart' show SheetGrid;
import 'pos.dart' show newId;

/// Klientët ose distributorët nga programi i vjetër, bashkë me borxhin.
Future<void> importPeople(BuildContext context, String kind, void Function() done) => modal<void>(context, kind == 'customers' ? 'Importo klientët dhe borxhet' : 'Importo distributorët dhe borxhet', wide: true, (_) => _People(kind, done));

class _People extends StatefulWidget {
  const _People(this.kind, this.done);
  final String kind;
  final void Function() done;
  @override
  State<_People> createState() => _PeopleState();
}

class _PeopleState extends State<_People> with Queries, Busy {
  late final recent = query();
  String file = '', key = newId();
  String? err;
  List<Sheet> sheets = [];
  int at = 0;
  late PeopleMap map;
  List<J> have = [];
  List<PeopleLine> lines = [];
  Map<String, String> get fields => kPeople[widget.kind]!;
  bool get customers => widget.kind == 'customers';

  static Future<List<Sheet>> _read(Uint8List b) => Isolate.run(() => readTables(b));

  Future<void> open() => run(() async {
        final d = await pickDoc(kTableTypes);
        if (d == null) return;
        setState(() => err = null);
        try {
          final all = await _read(d.bytes), list = J.list(await api.call(customers ? '/customers' : '/supply/suppliers'));
          if (!mounted) return;
          setState(() {
            file = d.name;
            sheets = all;
            have = list;
            key = newId();
            show(all.indexed.reduce((a, b) => b.$2.rows.length > a.$2.rows.length ? b : a).$1);
          });
        } on NetworkError {
          setState(() => err = 'Importi kërkon lidhje me serverin.');
        } on Fail catch (e) {
          setState(() => err = e.message);
        }
      });

  void show(int i) {
    at = i;
    map = guessPeople(sheets[i], widget.kind);
    again();
  }

  void again() => lines = map.at('name') == null ? [] : readPeople(sheets[at], map, widget.kind, have);
  void change(void Function() f) => setState(() {
        f();
        again();
      });

  Future<void> save(List<PeopleLine> good) => run(() async {
        final total = good.fold(0, (a, l) => a + cents((l.data['debt'] as double?) ?? 0)), big = good.where((l) => ((l.data['debt'] as double?) ?? 0) >= 5000).toList();
        if (!await sure(context, [
          if (big.isNotEmpty) '«${big.first.data['name']}» del me borxh ${money(big.first.data['debt'] as double)}. A është kolona e duhur?',
          if (map.at('debt') == null) 'Nuk keni zgjedhur kolonën e borxhit: të gjithë hyjnë pa borxh.',
          if (lines.any((l) => l.error != null)) '${lines.where((l) => l.error != null).length} rreshta me gabime mbeten jashtë.',
        ])) {
          return;
        }
        final r = J.of(await api.call('/people-import', body: {'kind': widget.kind, 'storeId': session.store.s('id'), 'rows': [for (final l in good) l.data]}, key: key));
        toast('Hynë ${r.i('created')}, borxhi gjithsej ${money(euro(total))}.');
        widget.done();
        if (mounted) Navigator.pop(context);
      });

  Future<void> undo(J i) async {
    final k = newId();
    J? r;
    if (await ask(context, 'Kthe importin mbrapsht', text: '${customers ? 'Klientët' : 'Distributorët'} e importuar hiqen bashkë me borxhin. Ata që kanë pasur veprime pas importit mbeten.', submit: 'Kthe mbrapsht', onOk: (_) async => r = J.of(await api.call('/people-import/${i.s('id')}/undo', body: {}, key: k)))) {
      toast('${r!.i('removed')} u hoqën${r!.i('kept') > 0 ? ', ${r!.i('kept')} mbetën sepse janë përdorur' : ''}.');
      recent.reload();
      widget.done();
    }
  }

  @override
  Widget build(BuildContext context) {
    recent.use('/people-import?kind=${widget.kind}');
    if (sheets.isEmpty) {
      return Gap([
        Text('Hapni listën nga programi i vjetër, ose një tabelë që e keni shkruar nga fletorja: emri, telefoni dhe borxhi. ${customers ? 'Klientët' : 'Distributorët'} që ekzistojnë me të njëjtin emër nuk preken.'),
        const Muted('Excel (.xlsx, .xls), CSV, TXT, LibreOffice (.ods), XML, JSON, DBF dhe tabela HTML.'),
        Align(alignment: Alignment.centerLeft, child: Btn('Zgjidh skedarin', busy ? null : open, icon: LucideIcons.upload, kind: K.primary, busy: busy)),
        if (err != null) Note(err!, bad: true),
        if (recent.list.isNotEmpty)
          Panel(flush: true, title: 'Importet e fundit', child: Tbl<J>(recent.list, [
            Col('Koha', (i) => two(fmtTime(i.sn('createdAt')), i.s('userName'))), Col('Hynë', (i) => i.i('created'), right: true), Col('Borxhi', (i) => money(i.n('debt')), right: true, hide: true),
            Col('', (i) => i.has('undoneAt') ? const Pill('Kthyer') : i.b('canUndo') ? Btn('Kthe mbrapsht', () => undo(i), small: true) : const SizedBox(), right: true, w: 140),
          ])),
      ]);
    }
    final good = [for (final l in lines) if (l.error == null && !l.known) l], bad = [for (final l in lines) if (l.error != null) l], known = lines.where((l) => l.known && l.error == null).length;
    return Gap([
      Row(children: [Expanded(child: Text(file, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))), Btn('Skedar tjetër', busy ? null : open, small: true)]),
      if (sheets.length > 1) Sel('Fleta', '$at', [for (final (i, s) in sheets.indexed) ('$i', '${s.name.isEmpty ? 'Fleta ${i + 1}' : s.name} (${s.rows.length} rreshta)')], (v) => setState(() => show(int.parse(v)))),
      const Text('1. Shtypni numrin e rreshtit ku është i pari.   2. Mbi secilën kolonë zgjidhni çka është.'),
      SheetGrid(sheets[at], start: map.start, cols: map.cols, fields: fields, onStart: (n) => change(() => map.start = n), onCol: (i, f) => change(() => map.choose(i, f))),
      if (peopleDot(sheets[at], map) == null) Half(Sel('Sa është «1.250» në këtë skedar?', map.dot ? 'dot' : 'comma', const [('comma', 'Një mijë e dyqind e pesëdhjetë'), ('dot', 'Një presje njëzet e pesë')], (v) => change(() => map.dot = v == 'dot'))),
      if (map.at('name') == null) const Note('Zgjidhni kolonën «Emri».', bad: true)
      else ...[
        Note('${good.length} hyjnë${known > 0 ? ', $known ekzistojnë dhe nuk preken' : ''}${bad.isEmpty ? '' : ', ${bad.length} me gabime'}.'),
        if (bad.isNotEmpty) Panel(flush: true, title: 'Rreshtat me gabime', child: Tbl<PeopleLine>(bad.take(30).toList(), [Col('Rreshti', (l) => '${l.row}', w: 82), Col('Gabimi', (l) => two(l.error!, l.data['name'] as String))])),
        if (good.isNotEmpty) Panel(flush: true, title: 'Kështu do të hyjnë', child: Tbl<PeopleLine>(good.take(8).toList(), [Col('Emri', (l) => two(l.data['name'] as String, l.data['phone'] as String?)), Col('Borxhi', (l) => money((l.data['debt'] as double?) ?? 0), right: true)])),
        if (!customers && session.stores.length > 1) Muted('Borxhi shënohet te pika «${session.store.s('name')}».'),
        Align(alignment: Alignment.centerRight, child: Btn('Importo ${good.length}, borxhi ${money(euro(good.fold(0, (a, l) => a + cents((l.data['debt'] as double?) ?? 0))))}', good.isEmpty ? null : () => save(good), kind: K.primary, busy: busy)),
      ],
    ]);
  }
}

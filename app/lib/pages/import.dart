import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/csv.dart';
import '../core/dates.dart';
import '../core/import.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/session.dart';
import '../core/table.dart';
import '../files.dart';
import '../theme.dart';
import '../ui.dart';
import 'pos.dart' show newId;

/// Importi nga një program tjetër: skedari hapet si tabelë dhe përdoruesi tregon ku fillojnë produktet dhe çka është secila kolonë.
Future<void> importProducts(BuildContext context, void Function() done) => modal<void>(context, 'Importo produktet', wide: true, (m) => _Import(done));

class _Import extends StatefulWidget {
  const _Import(this.done);
  final void Function() done;
  @override
  State<_Import> createState() => _ImportState();
}

class _ImportState extends State<_Import> with Busy {
  final store = session.store, recent = Q();
  String file = '', stock = 'new', key = newId();
  String? err;
  List<Sheet> sheets = [];
  int at = 0;
  late ImportMap map;
  List<J> products = [];
  final fixes = <int, Map<String, String>>{}, without = <int>{};
  ImportResult? result;
  bool unsure = false;
  Sheet get sheet => sheets[at];

  @override
  void initState() {
    super.initState();
    recent
      ..addListener(() {
        if (mounted) setState(() {});
      })
      ..use('/products/import');
  }

  @override
  void dispose() {
    recent.dispose();
    super.dispose();
  }

  // Veçmas, që puna në sfond të marrë me vete vetëm skedarin dhe jo faqen.
  static Future<List<Sheet>> _read(Uint8List b) => Isolate.run(() => readTables(b));

  Future<void> open() => run(() async {
        final d = await pickDoc(kTableTypes);
        if (d == null) return;
        setState(() {
          err = null;
          result = null;
          sheets = [];
        });
        try {
          final all = await _read(d.bytes);
          final list = J.list(await api.call('/products?storeId=${store.s('id')}'));
          if (!mounted) return;
          setState(() {
            file = d.name;
            sheets = all;
            products = list;
            key = newId();
            // Fleta me më shumë rreshta zakonisht është lista e produkteve.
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
    fixes.clear();
    without.clear();
    // I njëjti format si herën e kaluar hapet i rregulluar.
    map = ImportMap.of(local.json(formatKey(sheet)), sheet.width) ?? guess(sheet);
    if (map.start >= sheet.rows.length) map = guess(sheet);
    again();
  }

  void again() {
    unsure = usesDot(sheet, map) == null;
    final ready = map.at('name') != null || map.at('barcode') != null;
    result = ready ? readImport(sheet, map, products, vat: session.business.n('defaultVat'), fixes: fixes, without: without) : null;
  }

  void change(void Function() f) => setState(() {
        f();
        again();
      });

  Future<void> save() => run(() async {
        final r = result!, good = r.good;
        double? was(ImportLine l) => l.old?.nn('salePrice');
        final jumps = [for (final l in good) if (was(l) case final a? when a > 0) if (l.data['salePrice'] case final double b when b >= a * 5 || b <= a / 5) l];
        final losses = good.where((l) => l.notes.any((n) => n.startsWith('Shitja '))).length, olds = good.where((l) => l.old != null).length;
        if (!await sure(context, [
          if (jumps.isNotEmpty) '${jumps.length} çmime ndryshojnë pesë herë ose më shumë, p.sh. «${jumps.first.old!.s('name')}» nga ${money(was(jumps.first))} në ${money(jumps.first.data['salePrice'] as double)}. A është kolona e duhur?',
          if (losses > 0) '$losses produkte do të shiten nën çmimin e blerjes.',
          if (map.at('stock') != null && stock == 'all' && olds > 0) 'Stoku i $olds produkteve që ekzistojnë zëvendësohet me atë të skedarit. Shitjet e bëra pas eksportit nuk zbriten.',
          if (r.bad.isNotEmpty) '${r.bad.length} rreshta me gabime mbeten jashtë.',
        ])) {
          return;
        }
        final d = J.of(await api.call('/products/import', body: {'storeId': store.s('id'), 'stock': map.at('stock') == null ? 'none' : stock, 'rows': [for (final l in good) l.data]}, key: key));
        local.setJson(formatKey(sheet), map.json());
        toast('${d.i('created')} të reja, ${d.i('updated')} të përditësuara.');
        widget.done();
        if (mounted) Navigator.pop(context);
      });

  Future<void> undo(J i) async {
    final k = newId();
    J? r;
    if (await ask(context, 'Kthe importin mbrapsht', text: 'Produktet e reja hiqen dhe të tjerat kthehen si ishin. Çka është shitur ose ndryshuar pas importit nuk preket.', submit: 'Kthe mbrapsht', onOk: (_) async => r = J.of(await api.call('/products/import/${i.s('id')}/undo', body: {}, key: k)))) {
      toast('${r!.i('removed')} u hoqën, ${r!.i('restored')} u kthyen${r!.i('kept') > 0 ? ', ${r!.i('kept')} mbetën sepse janë përdorur' : ''}.');
      recent.reload();
      widget.done();
    }
  }

  void repair(ImportLine l) {
    final c = {for (final f in ['name', 'barcode', 'salePrice']) f: ctl(fixes[l.row]?[f] ?? switch (map.at(f)) { null => '', final i => cellText(sheet.rows[l.row - 1].elementAtOrNull(i)) })};
    modal<void>(context, 'Rreshti ${l.row}', (m) => FormBox(submit: 'Rregullo', extra: Btn('Lëre jashtë', () {
          Navigator.pop(m);
          change(() => without.add(l.row));
        }), onSave: () async {
          Navigator.pop(m);
          change(() => fixes[l.row] = {for (final e in c.entries) e.key: e.value.text.trim()});
        }, children: [Note(l.error!, bad: true), for (final e in c.entries) Txt(kFields[e.key]!, e.value, plain: true, max: 200)]));
  }

  @override
  Widget build(BuildContext context) => sheets.isEmpty ? _choose() : _sheet();

  Widget _choose() => Gap([
        const Text('Eksportojeni listën nga programi i vjetër dhe hapeni këtu, ashtu siç është. Pastaj tregoni ku fillojnë produktet dhe cila kolonë është emri, çmimi e të tjerat.'),
        const Muted('Excel (.xlsx, .xls), CSV, TXT, LibreOffice (.ods), XML, JSON, DBF dhe tabela HTML.'),
        Wrap(spacing: 9, runSpacing: 9, children: [
          Btn('Zgjidh skedarin', busy ? null : open, icon: LucideIcons.upload, kind: K.primary, busy: busy),
          Btn('Ruaj shembullin', () => saveDoc('produktet-shembull.csv', utf8.encode(csvTemplate)).catchError(fail)),
        ]),
        if (err != null) Note(err!, bad: true),
        if (recent.list.isNotEmpty)
          Panel(flush: true, title: 'Importet e fundit', child: Tbl<J>(recent.list, [
            Col('Koha', (i) => two(fmtTime(i.sn('createdAt')), '${i.s('userName')}, ${i.s('store')}')), Col('Produkte', (i) => '${i.i('created')} të reja, ${i.i('updated')} të ndryshuara'),
            Col('', (i) => i.has('undoneAt') ? const Pill('Kthyer') : i.b('canUndo') ? Btn('Kthe mbrapsht', () => undo(i), small: true) : const SizedBox(), right: true, w: 140),
          ])),
      ]);

  Widget _sheet() {
    final r = result, good = r?.good ?? const [], bad = r?.bad ?? const [], noted = good.where((l) => l.notes.isNotEmpty).toList(), fresh = good.where((l) => l.old == null).length;
    Widget vat(String f, bool net, void Function(bool) set) => Half(Sel('${kFields[f]} në skedar', net ? 'net' : 'gross', const [('gross', 'Me TVSH'), ('net', 'Pa TVSH')], (v) => change(() => set(v == 'net'))));
    return Gap([
      Row(children: [
        Expanded(child: Text(file, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
        Btn('Skedar tjetër', busy ? null : open, small: true),
      ]),
      if (sheets.length > 1) Sel('Fleta', '$at', [for (final (i, s) in sheets.indexed) ('$i', '${s.name.isEmpty ? 'Fleta ${i + 1}' : s.name} (${s.rows.length} rreshta)')], (v) => setState(() => show(int.parse(v)))),
      const Text('1. Shtypni numrin e rreshtit ku është produkti i parë.   2. Mbi secilën kolonë zgjidhni çka është.'),
      SheetGrid(sheet, start: map.start, cols: map.cols, fields: kFields, without: without, onStart: (n) => change(() => map.start = n), onCol: (i, f) => change(() => map.choose(i, f))),
      Wrap(spacing: 14, runSpacing: 12, children: [
        for (final w in [
          if (map.at('salePrice') != null) vat('salePrice', map.saleNet, (v) => map.saleNet = v),
          if (map.at('costPrice') != null) vat('costPrice', map.costNet, (v) => map.costNet = v),
          if (map.at('stock') != null && session.can('stock.adjust')) Half(Sel('Stoku hyn te «${store.s('name')}»', stock, const [('new', 'Vetëm te produktet e reja'), ('all', 'Zëvendëso te të gjitha'), ('none', 'Mos e merr stokun')], (v) => change(() => stock = v))),
          if (unsure) Half(Sel('Sa është «1.250» në këtë skedar?', map.dot ? 'dot' : 'comma', const [('comma', 'Një mijë e dyqind e pesëdhjetë'), ('dot', 'Një presje njëzet e pesë')], (v) => change(() => map.dot = v == 'dot'))),
        ])
          SizedBox(width: context.phone ? double.infinity : 270, child: w),
      ]),
      if (r == null)
        const Note('Zgjidhni së paku kolonën «Emri» ose «Barkodi».', bad: true)
      else ...[
        Note('$fresh të reja, ${good.length - fresh} përditësohen${bad.isEmpty ? '' : ', ${bad.length} me gabime'}${r.skipped > 0 ? '. ${r.skipped} rreshta që nuk janë produkte u lanë jashtë' : ''}.'),
        if (bad.isNotEmpty)
          Panel(flush: true, title: 'Rreshtat me gabime', child: Tbl<ImportLine>(bad.take(30).toList(), [
            Col('Rreshti', (l) => '${l.row}', w: 82), Col('Gabimi', (l) => two(l.error!, l.data['name'] as String)), Col('', (l) => Btn('Rregullo', () => repair(l), small: true), right: true, w: 110),
          ])),
        if (bad.length > 30) Muted('dhe ${bad.length - 30} të tjerë. Nëse janë shumë, kontrolloni kolonat dhe rreshtin e parë.'),
        if (noted.isNotEmpty) Muted('${noted.length} vërejtje, p.sh. rreshti ${noted.first.row}: ${noted.first.notes.first}.', small: false),
        if (good.isNotEmpty)
          Panel(flush: true, title: 'Kështu do të hyjnë', child: Tbl<ImportLine>(good.take(5).toList(), [
            Col('Produkti', (l) => two(l.data['name'] as String == '' ? l.old!.s('name') : l.data['name'] as String, l.codes.isEmpty ? 'Pa barkod' : l.codes.join(', '))), Col('', (l) => l.old == null ? const Pill('I ri', Tone.good) : const Pill('Ndryshon'), hide: true),
            Col('Blerja', (l) => switch (l.data['costPrice']) { final double v => money(v), _ => '—' }, right: true, hide: true), Col('Shitja', (l) => switch (l.data['salePrice']) { final double v => money(v), _ => '—' }, right: true), Col('Stoku', (l) => switch (l.data['stock']) { final double v => qty(v), _ => '—' }, right: true),
          ])),
        Align(alignment: Alignment.centerRight, child: Btn('Importo ${good.length} produkte', good.isEmpty ? null : save, kind: K.primary, busy: busy)),
      ],
    ]);
  }
}

/// Skedari si tabelë: shtypet rreshti i parë dhe mbi secilën kolonë zgjidhet çka është.
class SheetGrid extends StatefulWidget {
  const SheetGrid(this.sheet, {super.key, required this.start, required this.cols, required this.fields, required this.onStart, required this.onCol, this.without = const {}});
  final Sheet sheet;
  final int start;
  final List<String?> cols;
  final Map<String, String> fields;
  final Set<int> without;
  final void Function(int row) onStart;
  final void Function(int col, String? field) onCol;
  @override
  State<SheetGrid> createState() => _SheetGridState();
}

class _SheetGridState extends State<SheetGrid> {
  final across = ScrollController();
  @override
  void dispose() {
    across.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p, sheet = widget.sheet, w = sheet.width, start = widget.start, cols = widget.cols, from = start > 25 ? start - 25 : 0, count = (sheet.rows.length - from).clamp(0, 200);
    const cell = 148.0, number = 54.0;
    return Container(
      height: 330, decoration: BoxDecoration(border: Border.all(color: p.line), borderRadius: BorderRadius.circular(10)), clipBehavior: Clip.antiAlias,
      child: Scrollbar(
        controller: across, thumbVisibility: true,
        child: SingleChildScrollView(
          controller: across, scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: number + w * cell,
            child: Column(children: [
              Container(
                color: p.sunk, padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  const SizedBox(width: number),
                  for (var i = 0; i < w; i++)
                    Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: SizedBox(width: cell - 8, child: Sel('Kolona ${i + 1}', cols[i] ?? '', [('', 'Mos e merr'), for (final f in widget.fields.entries) (f.key, f.value)], (v) => widget.onCol(i, v.isEmpty ? null : v), bare: true))),
                ]),
              ),
              Expanded(
                child: ListView.builder(
                  key: ValueKey('${identityHashCode(sheet)}:$from'), itemCount: count, itemExtent: 34,
                  itemBuilder: (_, k) {
                    final n = from + k, r = sheet.rows[n], first = n == start, off = n < start || widget.without.contains(n + 1);
                    return Container(
                      color: first ? p.goodBg : off ? p.sunk : null,
                      child: Row(children: [
                        InkWell(
                          key: ValueKey('rreshti:${n + 1}'),
                          onTap: () => widget.onStart(n),
                          child: Container(width: number, height: 34, alignment: Alignment.center, color: first ? p.brand : null, child: Text('${n + 1}', semanticsLabel: 'Fillo te rreshti ${n + 1}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: first ? p.brandInk : p.muted))),
                        ),
                        for (var i = 0; i < w; i++)
                          SizedBox(width: cell, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 9), child: Text(i < r.length ? cellText(r[i]) : '', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: off || cols[i] == null ? p.muted : p.ink, fontWeight: !off && cols[i] != null ? FontWeight.w500 : null)))),
                      ]),
                    );
                  },
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

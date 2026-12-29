import 'dart:math';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/dates.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/session.dart';
import '../theme.dart';
import '../ui.dart';
import 'count.dart';
import 'giveback.dart';
import 'pos.dart' show newId;

const _types = {'sale': 'Shitje', 'return': 'Kthim', 'void': 'Anulim', 'purchase': 'Pranim malli', 'adjust': 'Korrigjim', 'waste': 'Dëmtim/skadim', 'inventory': 'Inventar', 'transfer_in': 'Transfer (hyrje)', 'transfer_out': 'Transfer (dalje)', 'supplier_return': 'Kthim te distributori', 'initial': 'Stok fillestar'};
bool _low(J x) => x.n('minStock') > 0 && x.n('qty') <= x.n('minStock');

/// Shtimi, heqja ose dëmtimi i një produkti në pikën [sid]. [now] është stoku i tanishëm.
void adjustStock(BuildContext context, String sid, J x, double now, {double? waste, String? id, String? expiry, required void Function() done}) {
  final n = ctl(numText(waste)), note = ctl(waste == null ? '' : 'Skaduar');
  var type = waste == null ? 'in' : 'waste';
  final key = newId(), pid = id ?? x.s('id');
  modal<void>(context, x.sn('name') ?? x.s('product'), (m) => Live(builder: (_, set) {
        final v = parseNum(n.text) ?? 0;
        return FormBox(onSave: () async {
          final v = parseNum(n.text) ?? 0;
          if (v <= 0) throw const Fail('Shkruani sasinë.');
          final by = type == 'in' ? v : -v;
          if (!await sure(m, [
            if (by < 0 && v > now) 'Po hiqni ${qty(v)}, por në stok ka vetëm ${qty(now)}. Stoku do të dalë nën zero.',
            if (by > 0 && v >= 1000) 'Po shtoni ${qty(v)} ${x.s('unit')}. A është sasia e saktë?',
          ])) {
            return;
          }
          final r = await session.act('Stoku: ${x.sn('name') ?? x.s('product')} ${by > 0 ? '+' : ''}${qty(by)}', '/stock/adjust', {'storeId': sid, 'productId': pid, 'type': type == 'waste' ? 'waste' : 'adjust', 'qty': by, 'note': orNull(note), 'expiryDate': type == 'waste' ? expiry : null}, key: key, queued: () => session.patchStock(sid, {pid: by}));
          toast(said(r, 'Stoku u korrigjua.'));
          if (m.mounted) Navigator.pop(m);
          done();
        }, children: [
          Half(Sel('Veprimi', type, const [('in', 'Shto në stok'), ('out', 'Hiq nga stoku'), ('waste', 'Dëmtuar ose skaduar')], (v) => set(() => type = v))),
          Half(Txt('Sasia (${x.s('unit')})', n, number: true, dec: 3, most: 999999, weight: true, required: true, auto: true, hint: 'Tani ${qty(now)}, pas ruajtjes ${qty(now + (type == 'in' ? v : -v))}', onChanged: (_) => set(() {}))),
          Txt('Arsyeja', note, placeholder: 'Nuk është e detyrueshme'),
        ]);
      }));
}

class StockPage extends StatefulWidget {
  const StockPage({super.key});
  @override
  State<StockPage> createState() => _StockPageState();
}

class _StockPageState extends State<StockPage> with Queries, Busy, Wishes {
  @override
  String get wishPage => 'stock';
  @override
  void take(String what, J of) => setState(() {
        tab = what == 'low' ? 'now' : what == 'today' ? 'inv' : what;
        if (what == 'low') f = 'low';
      });

  String tab = 'now', text = '', f = '', days = '30';
  Period p = (from: today(-6), to: today());
  J? only;

  /// Inventari dhe transferi nuk kryhen dy herë edhe nëse përgjigjja humbet.
  String key = newId();
  late final q = query(), moves = query(), exp = query();
  final store = session.store, edit = session.can('stock.adjust'), costs = session.can('products.cost');
  String get sid => store.s('id');
  late Map<String, String> counts = {for (final e in (local.json('inventory:$sid') as Map? ?? {}).entries) '${e.key}': '${e.value}'};
  late final others = [for (final s in session.stores) if (s.s('id') != sid) s];
  late String to = others.firstOrNull?.s('id') ?? '';
  Map<String, String> move = {};

  @override
  Widget build(BuildContext context) {
    q.use('/products?storeId=$sid');
    final many = session.stores.length > 1;
    return PageBody(title: 'Stoku', sub: many ? '${store.s('name')}${session.storeId.isEmpty ? ' (zgjidhni pikën lart)' : ''}' : null, onRefresh: q.reload, children: [
      Seg(tab, [('now', 'Gjendja'), ('moves', 'Lëvizjet'), ('exp', 'Skadencat'), if (edit) ('inv', 'Inventarizimi'), if (edit && many) ('tr', 'Transferi')], (v) => setState(() => tab = v)),
      Load(q, () => Gap(by: 14, switch (tab) { 'moves' => _moves(), 'exp' => _expiring(), 'inv' => _inventory(), 'tr' => _transfer(), _ => _now() })),
    ]);
  }

  List<Widget> _now() {
    final all = q.list, s = text.trim().toLowerCase();
    final rows = [for (final x in all) if ((s.isEmpty || x.s('name').toLowerCase().contains(s) || x.ss('barcodes').any((b) => b.contains(s))) && switch (f) { 'low' => _low(x), 'neg' => x.n('qty') < 0, 'zero' => x.n('qty') == 0, _ => true }) x];
    return [
      Stats([Stat('Produkte', all.length), Stat('Afër përfundimit', all.where(_low).length), Stat('Pa stok', all.where((x) => x.n('qty') <= 0).length), if (costs) Stat('Vlera e stokut (blerje)', money(all.fold(0.0, (a, x) => a! + max(0, x.n('qty')) * x.n('costPrice'))))]),
      Filters([SearchBox('Emri ose barkodi', (v) => setState(() => text = v)), Sel('Filtri', f, const [('', 'Të gjitha'), ('low', 'Afër përfundimit'), ('zero', 'Zero'), ('neg', 'Nën zero')], (v) => setState(() => f = v), bare: true)]),
      Panel(flush: true, child: Tbl<J>(rows, [Col('Produkti', (x) => x.s('name')), Col('Kategoria', (x) => x.sn('category') ?? '—', hide: true), Col('Minimumi', (x) => x.n('minStock') > 0 ? qty(x.n('minStock')) : '—', right: true), Col('Stoku', (x) => Pill('${qty(x.n('qty'))} ${x.s('unit')}', x.n('qty') <= 0 ? Tone.bad : _low(x) ? Tone.warn : Tone.plain), right: true)], onRow: edit ? (x) => adjust(x, x.n('qty')) : null)),
    ];
  }

  void adjust(J x, double now, {double? waste, String? id, String? expiry}) => adjustStock(context, sid, x, now, waste: waste, id: id, expiry: expiry, done: () {
        q.reload();
        if (tab == 'exp') exp.reload();
      });

  List<Widget> _moves() {
    moves.use('/stock/movements${qs({'storeId': sid, 'productId': only?.s('id'), 'from': p.from, 'to': p.to})}');
    return [
      PeriodPicker(p, (v) => setState(() => p = v)),
      if (only != null) Wrap(spacing: 9, crossAxisAlignment: WrapCrossAlignment.center, children: [Pill(only!.s('name')), Btn('Hiq filtrin', () => setState(() => only = null), small: true)]) else ProductSearch(q.list, (x) => setState(() => only = x)),
      Load(moves, () => Panel(flush: true, child: Tbl<J>(moves.list, [
            Col('Koha', (r) => fmtTime(r.sn('createdAt'))), Col('Produkti', (r) => r.s('product')), Col('Lloji', (r) => two(_types[r.s('type')] ?? r.s('type'), r.sn('note'))), Col('Punëtori', (r) => r.s('userName'), hide: true),
            Col('Sasia', (r) => _sign(r.n('qty')), right: true), Col('Mbeti', (r) => qty(r.n('qtyAfter')), right: true, hide: true),
          ], empty: 'Asnjë lëvizje në këtë periudhë.'))),
    ];
  }

  Widget _sign(double v) => Amount('${v > 0 ? '+' : ''}${qty(v)}', color: v < 0 ? context.p.bad : v > 0 ? context.p.good : null);

  List<Widget> _expiring() {
    exp.use('/stock/expiring?storeId=$sid&days=$days');
    return [
      SizedBox(width: 220, child: Sel('Afati', days, [for (final d in [7, 14, 30, 60, 90]) ('$d', 'Brenda $d ditësh')], (v) => setState(() => days = v), bare: true)),
      const Muted('Llogaritet nga datat e shënuara gjatë pranimit, duke supozuar se malli i vjetër shitet i pari.'),
      Load(exp, () {
        if (exp.list.isEmpty) return const Panel(child: Empty('Asnjë produkt nuk skadon në këtë afat.'));
        final supply = session.can('supply.manage');
        // Sipas distributorit që e solli, që të kthehet bashkë.
        return Gap(by: 14, [
          for (final MapEntry(value: goods) in groupBy(exp.list, (r) => r.s('supplierId')).entries)
            Panel(flush: true, title: goods.first.sn('supplier') ?? 'Pa distributor', actions: [
              if (supply && goods.first.has('supplierId')) ...[
                Btn('Shkruaji', () => askSupplier(context, goods), icon: LucideIcons.messageCircle, small: true),
                Btn('Kthe mallin', () => giveBack(context, storeId: sid, supplier: goods.first.s('supplierId'), goods: goods, done: () {
                      q.reload();
                      exp.reload();
                    }), icon: LucideIcons.undo2, small: true),
              ],
            ], child: Tbl<J>(goods, [
            Col('Produkti', (r) => r.s('product')), Col('Skadon', (r) => Pill(fmtDate(r.sn('expiryDate')), r.s('expiryDate').compareTo(today(2)) <= 0 ? Tone.bad : Tone.warn)), Col('Sasia', (r) => '${qty(r.n('qty'))} ${r.s('unit')}', right: true),
            if (edit) Col('', (r) => Btn('Hiqe nga stoku', () => adjust(r, q.list.where((x) => x.s('id') == r.s('productId')).firstOrNull?.n('qty') ?? r.n('qty'), waste: r.n('qty'), id: r.s('productId'), expiry: r.sn('expiryDate')), small: true), right: true, w: 160),
            ])),
        ]);
      }),
    ];
  }

  void setCounts(Map<String, String> c) {
    local.setJson('inventory:$sid', c.isEmpty ? null : c);
    setState(() => counts = c);
  }

  List<Widget> _inventory() {
    final by = {for (final x in q.list) x.s('id'): x};
    final rows = [for (final id in counts.keys.toList().reversed) ?by[id]];
    double? diff(J x) => switch (parseNum(counts[x.s('id')])) { null => null, final n => round3(n - x.n('qty')) };
    return [
      TodayCount(sid, q.reload),
      const Muted('Për inventar të plotë: skanoni ose kërkoni produktin dhe shkruani sasinë e numëruar. Numërimi ruhet në këtë pajisje derisa ta përfundoni.', small: false),
      ProductSearch(q.list, (x) {
        final c = {...counts}, old = c.remove(x.s('id'));
        setCounts({...c, x.s('id'): old ?? ''});
      }),
      Panel(flush: true, child: Tbl<J>(rows, [
        Col('Produkti', (x) => two(x.s('name'), context.phone ? 'Sistemi ${qty(x.n('qty'))} ${x.s('unit')}' : null)), Col('Sistemi', (x) => '${qty(x.n('qty'))} ${x.s('unit')}', right: true, hide: true), Col('Numëruar', (x) => Cell('Numëruar: ${x.s('name')}', counts[x.s('id')] ?? '', (v) => setCounts({...counts, x.s('id'): v})), right: true, w: 112),
        Col('Diferenca', (x) => switch (diff(x)) { null => '—', final d => _sign(d) }, right: true), if (costs) Col('Vlera', (x) => Diff((diff(x) ?? 0) * x.n('costPrice')), right: true, hide: true),
      ], empty: 'Asnjë produkt i numëruar ende.')),
      Wrap(alignment: WrapAlignment.end, spacing: 9, runSpacing: 9, children: [
        Btn('Fillo nga e para', rows.isEmpty ? null : () => ask(context, 'Fshi numërimin', text: '${rows.length} produkte të numëruara do të hiqen nga lista.', submit: 'Fillo nga e para', onOk: (_) async => setCounts({}))),
        Btn('Përfundo inventarin', rows.isEmpty ? null : () => run(() async {
              checkNumbers(counts.values);
              final items = [for (final x in rows) {'productId': x.s('id'), 'counted': parseNum(counts[x.s('id')])}];
              if (items.any((i) => i['counted'] == null || (i['counted'] as double) < 0)) throw const Fail('Disa produkte janë pa sasi të numëruar.');
              if (!await sure(context, [for (final x in rows) if (diff(x)!.abs() >= max(20, x.n('qty').abs() / 2)) '«${x.s('name')}»: numëruat ${qty(parseNum(counts[x.s('id')]))}, sistemi ka ${qty(x.n('qty'))}.'], title: 'Diferenca të mëdha')) return;
              final r = await session.act('Inventar, ${items.length} produkte', '/stock/inventory', {'storeId': sid, 'items': items}, key: key, queued: () => session.patchStock(sid, {for (final i in items) '${i['productId']}': i['counted'] as double}, set: true));
              key = newId();
              setCounts({});
              toast(r == null ? said(r, 'Inventari u ruajt.') : 'Inventari u ruajt, ${r['changed']} produkte me diferencë.');
              q.reload();
              setState(() => tab = 'now');
            }), kind: K.primary, busy: busy),
      ]),
    ];
  }

  List<Widget> _transfer() {
    final rows = [for (final id in move.keys) ...q.list.where((x) => x.s('id') == id)];
    return [
      Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [Text('Nga ${store.s('name')} te'), SizedBox(width: 230, child: Sel('Te pika', to, [for (final s in others) (s.s('id'), s.s('name'))], (v) => setState(() => to = v), bare: true))]),
      ProductSearch(q.list, (x) => setState(() => move = {...move, x.s('id'): move[x.s('id')] ?? '1'})),
      Panel(flush: true, child: Tbl<J>(rows, [
        Col('Produkti', (x) => two(x.s('name'), context.phone ? 'Në stok ${qty(x.n('qty'))}' : null)), Col('Në stok', (x) => qty(x.n('qty')), right: true, hide: true), Col('Sasia', (x) => Cell('Sasia: ${x.s('name')}', move[x.s('id')]!, (v) => setState(() => move[x.s('id')] = v)), right: true, w: 112),
        Col('', (x) => Btn('Hiq', () => setState(() => move = {...move}..remove(x.s('id'))), small: true), right: true),
      ], empty: 'Shtoni produktet për transfer.')),
      Align(alignment: Alignment.centerRight, child: Btn('Kryej transferin', rows.isEmpty ? null : () => run(() async {
            checkNumbers(move.values);
            for (final x in rows) {
              if ((parseNum(move[x.s('id')]) ?? 0) > x.n('qty')) throw Fail('«${x.s('name')}»: në stok ka vetëm ${qty(x.n('qty'))}.');
            }
            final items = [for (final e in move.entries) {'productId': e.key, 'qty': parseNum(e.value)}];
            if (items.any((i) => i['qty'] == null || (i['qty'] as double) <= 0)) throw const Fail('Kontrolloni sasitë.');
            final r = await session.act('Transfer, ${items.length} produkte', '/stock/transfer', {'fromStoreId': sid, 'toStoreId': to, 'items': items}, key: key, queued: () {
              final by = {for (final i in items) '${i['productId']}': i['qty'] as double};
              session.patchStock(sid, by.map((k, v) => MapEntry(k, -v)));
              session.patchStock(to, by);
            });
            key = newId();
            toast(said(r, 'Transferi u krye.'));
            q.reload();
            setState(() {
              move = {};
              tab = 'now';
            });
          }), kind: K.primary, busy: busy)),
    ];
  }
}

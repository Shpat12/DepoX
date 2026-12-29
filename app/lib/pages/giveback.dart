import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/dates.dart';
import '../core/json.dart';
import '../core/message.dart';
import '../core/money.dart';
import '../core/print.dart';
import '../core/session.dart';
import '../theme.dart';
import '../ui.dart';
import 'pos.dart' show byWeight, newId;
import 'sales.dart';

class _Line {
  _Line(this.id, this.name, this.unit, this.have, {this.q = '1', required this.c});
  final String id, name, unit;
  final double have;

  /// Skadencat nga lista: cila datë dhe sa, e para ajo që skadon më herët.
  final lots = <(String, double)>[];
  String q, c;
  /// Si te serveri: çdo skadencë rrumbullakohet veç, që totali të dalë i njëjtë në cent.
  int get total => parseNum(q) == null ? 0 : _split(this).fold(0, (a, x) => a + costLine(x.$2, parseNum(c) ?? 0));
}

/// Sasia e rreshtit e ndarë sipas skadencave; çka tepron është mall pa datë të njohur.
List<(String?, double)> _split(_Line l) {
  var left = parseNum(l.q)!;
  final out = <(String?, double)>[];
  for (final (date, n) in l.lots) {
    final part = left < n ? left : n;
    if (part > 0) out.add((date, part));
    left = round3(left - part);
  }
  return [...out, if (left > 0) (null, left)];
}

/// Malli që i kthehet distributorit. [goods]: rreshtat e skadencave që nisin gati në listë.
Future<void> giveBack(BuildContext context, {required String storeId, String supplier = '', List<J> goods = const [], required void Function() done}) async {
  final List<J> products, firms;
  try {
    products = J.list((await api.read('/products?storeId=$storeId')).data);
    firms = J.list((await api.read('/supply/suppliers')).data);
  } catch (e) {
    return fail(e);
  }
  if (!context.mounted) return;
  final id = newId(), why = ctl(goods.isEmpty ? '' : 'Afër skadencës'), reg = TillRef(), by = {for (final p in products) p.s('id'): p}, lines = <_Line>[];
  // I njëjti produkt me disa skadenca bëhet një rresht.
  for (final g in goods) {
    final old = lines.where((l) => l.id == g.s('productId')).firstOrNull;
    if (old != null) {
      old.q = numText(round3(parseNum(old.q)! + g.n('qty')));
      old.lots.add((g.s('expiryDate'), g.n('qty')));
    } else {
      lines.add(_Line(g.s('productId'), g.s('product'), g.s('unit'), by[g.s('productId')]?.n('qty') ?? g.n('qty'), q: numText(g.n('qty')), c: numText(g.nn('unitCost')))..lots.add((g.s('expiryDate'), g.n('qty'))));
    }
  }
  var to = supplier, prices = <String, double>{}, money0 = false, method = 'cash';
  void add(J p, int step) {
    final l = lines.where((x) => x.id == p.s('id')).firstOrNull, n = round3((parseNum(l?.q ?? '') ?? 0) + step);
    if (l == null) {
      if (step > 0) lines.add(_Line(p.s('id'), p.s('name'), p.s('unit'), p.n('qty'), c: switch (prices[p.s('id')] ?? p.nn('costPrice')) { null || 0 => '', final v => numText(v) }));
    } else if (n <= 0) {
      lines.remove(l);
    } else if (!byWeight(p.s('unit'))) {
      l.q = numText(n);
    }
  }

  await modal<void>(context, 'Kthe mall te distributori', wide: true, (m) => Live(builder: (_, set) {
        void known(String s) => api.read('/supply/suppliers/$s').then((r) => prices = {for (final c in J.of(r.data).l('catalog')) c.s('productId'): c.n('price')}).ignore();
        if (to.isNotEmpty && prices.isEmpty) known(to);
        final firm = firms.where((f) => f.s('id') == to).firstOrNull, debt = cents(firm?.n('debt') ?? 0), total = lines.fold(0, (a, l) => a + l.total);
        // Vlera zbritet nga borxhi derisa ka; pjesa tjetër merret me para.
        final fromDebt = money0 ? 0 : (total < debt ? total : debt), cash = total - fromDebt;
        return FormBox(submit: 'Kthe, ${money(euro(total))}', onSave: () async {
          if (lines.isEmpty) throw const Fail('Shtoni së paku një produkt.');
          checkNumbers([for (final l in lines) l.q]);
          for (final l in lines) {
            if ((parseNum(l.q) ?? 0) <= 0) throw Fail('Kontrolloni sasinë e «${l.name}».');
            if (parseNum(l.c) == null || parseNum(l.c)! < 0) throw Fail('Shkruani me çfarë çmimi kthehet «${l.name}».');
          }
          if (!await sure(m, [
            for (final l in lines) if (parseNum(l.q)! > l.have) '«${l.name}»: po ktheni ${qty(parseNum(l.q))}, por në stok ka ${qty(l.have)}. Stoku do të dalë nën zero.',
            for (final l in lines) if (by[l.id]?.nn('costPrice') case final k? when k > 0 && parseNum(l.c)! >= k * 2) '«${l.name}»: çmimi ${money(parseNum(l.c))} është larg blerjes ${money(k)}.',
          ])) {
            return;
          }
          final r = await session.act('Kthim malli te ${firm?.s('name') ?? ''}', '/supply/returns', {
            'id': id, 'storeId': storeId, 'supplierId': to, 'reason': orNull(why), 'fromDebt': euro(fromDebt), 'method': cash > 0 ? method : null, 'registerId': cash > 0 && method == 'till' ? reg.id : null,
            'items': [for (final l in lines) for (final (date, n) in _split(l)) {'productId': l.id, 'qty': n, 'unitCost': parseNum(l.c), 'expiryDate': date}],
          }, key: id, total: euro(total), queued: () {
            session.patchStock(storeId, {for (final l in lines) l.id: -parseNum(l.q)!});
            if (fromDebt > 0) session.patchField((p) => p == '/supply/suppliers', to, 'debt', -euro(fromDebt));
          });
          toast(said(r, 'Malli u kthye. Stoku u ul${fromDebt > 0 ? ' dhe borxhi u zbrit' : ''}.'));
          if (m.mounted) Navigator.pop(m);
          done();
        }, children: [
          Half(Sel('Distributori', to, [for (final f in firms) (f.s('id'), f.s('name'))], (v) => set(() {
                to = v;
                prices = {};
              }), required: true)),
          Half(Txt('Arsyeja', why, placeholder: 'P.sh. skaduar, dëmtuar')),
          ProductSearch(products, (p) => set(() => add(p, 1)), count: (p) => lines.where((l) => l.id == p.s('id')).firstOrNull?.q ?? '0', step: (p, by) => set(() => add(p, by))),
          Tbl<_Line>([...lines], [
            Col('Produkti', (l) => two(l.name, 'në stok ${qty(l.have)} ${l.unit}')), Col('Sasia', (l) => Cell('Sasia: ${l.name}', l.q, (v) => set(() => l.q = v)), right: true, w: m.phone ? 88 : 110),
            Col('Çmimi', (l) => Cell('Çmimi: ${l.name}', l.c, (v) => set(() => l.c = v), dec: 4, weight: false), right: true, w: m.phone ? 92 : 110), Col('Vlera', (l) => money(euro(l.total)), right: true, hide: true),
            Col('', (l) => IcoBtn(LucideIcons.x, 'Hiq: ${l.name}', () => set(() => lines.remove(l))), w: 60),
          ], empty: 'Skanoni ose kërkoni mallin që kthehet.'),
          if (firm != null && total > 0) ...[
            if (debt > 0) Check('Merri të gjitha me para, mos i zbrit nga borxhi', money0, (v) => set(() => money0 = v)),
            PL([('Zbritet nga borxhi (${money(firm.n('debt'))})', money(euro(fromDebt)), 0), ('Merret me para', money(euro(cash)), 1)]),
            if (cash > 0) Half(Sel('Si i morët paratë', method, const [('cash', 'Cash (jashtë arkës)'), ('till', 'Cash në arkë'), ('bank', 'Bankë'), ('card', 'Kartelë')], (v) => set(() => method = v))),
            if (cash > 0 && method == 'till') Half(TillField(storeId, reg)),
          ],
        ]);
      }));
}

/// Mesazhi për distributorin me mallin që skadon.
Future<void> askSupplier(BuildContext context, List<J> goods) => writeMessage(context, 'Mesazh për ${goods.first.s('supplier')}', phone: goods.first.sn('supplierPhone'),
    text: 'Përshëndetje, nga ${session.business.s('name')}. Ky mall skadon së shpejti. A mund ta merrni mbrapsht?\n${goods.map((g) => '- ${g.s('product')}: ${qty(g.n('qty'))} ${g.s('unit')}, skadon ${fmtDate(g.sn('expiryDate'))}').join('\n')}');

/// Kthimet e kryera në një periudhë.
class ReturnsList extends StatefulWidget {
  const ReturnsList({super.key});
  @override
  State<ReturnsList> createState() => _ReturnsListState();
}

class _ReturnsListState extends State<ReturnsList> with Queries {
  Period p = (from: today(-30), to: today());
  late final q = query();
  @override
  Widget build(BuildContext context) {
    q.use('/supply/returns${qs({'storeId': session.storeId, 'from': p.from, 'to': p.to})}');
    String how(J r) => [if (r.n('fromDebt') > 0) 'nga borxhi ${money(r.n('fromDebt'))}', if (r.sn('method') case final k?) '${kMethods[k]} ${money(euro(cents(r.n('total')) - cents(r.n('fromDebt'))))}'].join(', ');
    return Gap(by: 14, [
      Align(alignment: Alignment.centerLeft, child: Btn('Kthe mall', () => giveBack(context, storeId: session.store.s('id'), done: q.reload), icon: LucideIcons.undo2)),
      PeriodPicker(p, (v) => setState(() => p = v)),
      Load(q, () => Panel(flush: true, child: Tbl<J>(q.list, [
            Col('Distributori', (r) => two(r.s('supplier'), '${fmtTime(r.sn('createdAt'))}, #${r.i('number')}')), Col('Arsyeja', (r) => r.sn('reason') ?? '—', hide: true), Col('Si u zbrit', how, hide: true), Col('Vlera', (r) => money(r.n('total')), right: true),
          ], empty: 'Asnjë kthim në këtë periudhë.', onRow: (r) => modal<void>(context, 'Kthimi #${r.i('number')}, ${r.s('supplier')}', (m) => Fetch('/supply/returns/${r.s('id')}', (_, d) => Load(d, () => Gap([
                Muted('${fmtTime(r.sn('createdAt'))}, ${r.s('store')}, ${r.s('userName')}${r.sn('reason') == null ? '' : '. ${r.s('reason')}'}', small: false),
                Tbl<J>(d.row!.l('items'), [Col('Produkti', (i) => i.s('name')), Col('Sasia', (i) => '${qty(i.n('qty'))} ${i.s('unit')}', right: true), Col('Çmimi', (i) => money(i.n('unitCost')), right: true, hide: true), Col('Vlera', (i) => money(i.n('total')), right: true)]),
                Muted(how(r), small: false),
              ]))))))),
    ]);
  }
}

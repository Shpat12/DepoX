import 'dart:math';

import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../core/api.dart';
import '../core/dates.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/print.dart';
import '../core/session.dart';
import '../core/tax.dart';
import '../files.dart';
import '../theme.dart';
import '../ui.dart';
import 'giveback.dart';
import 'invoice.dart';
import 'people.dart';
import 'pos.dart' show byWeight, newId;
import 'products.dart';
import 'sales.dart';

const _states = {'ordered': (Tone.warn, 'Në pritje'), 'received': (Tone.good, 'Pranuar'), 'cancelled': (Tone.plain, 'Anuluar')};
Widget _pay(J r) => r.n('paid') >= r.n('total') ? const Pill('Paguar', Tone.good) : Pill('Mbeten ${money(r.n('total') - r.n('paid'))}', r.has('dueDate') && r.s('dueDate').compareTo(today()) < 0 ? Tone.bad : Tone.warn);
String _inv(J p) => p.sn('invoiceNumber') ?? '#${p.i('number')}';

/// Çmimi i njohur i blerjes. I panjohur (ose i fshehur për këtë punëtor) mbetet bosh: një 0 e harruar do ta prishte koston mesatare.
String _known(double? v) => v == null || v == 0 ? '' : numText(v);

/// Një rresht i faturës ose i porosisë.
class _Item {
  _Item(this.p, {this.q = '1', required this.c, this.sale = ''});
  final J p;
  String q, c, sale, exp = '';

  /// Sasia që thotë fatura; dallimi nga ajo që erdhi shënohet te pranimi.
  double? billed;
  int get total => costLine(parseNum(q) ?? 0, parseNum(c) ?? 0);
}

class SupplyPage extends StatefulWidget {
  const SupplyPage({super.key});
  @override
  State<SupplyPage> createState() => _SupplyPageState();
}

class _SupplyPageState extends State<SupplyPage> with Queries, Busy, Wishes {
  final manage = session.can('supply.manage'), payer = session.can('supply.pay'), store = session.store;
  late String tab = manage ? 'buy' : 'sup';
  Period p = (from: today(-30), to: today());
  String days = '14', loose = '';
  Map<String, String> ed = {};
  String key = newId();
  late final sup = query(), buys = query(), orders = query(), hints = query();

  @override
  String get wishPage => 'supply';
  @override
  void take(String what, J of) async {
    if (what == 'suggest' || what == 'sup') return go(what);
    // Dritaret kanë nevojë për listën e distributorëve.
    await sup.ready();
    if (!mounted) return;
    switch (what) {
      case 'receive':
        receive();
      case 'order':
        newOrder();
      case 'new':
        go('sup');
        supplierForm();
      case 'back':
        go('back');
        giveBack(context, storeId: store.s('id'), supplier: of.s('id'), done: reload);
      case 'one':
        go('sup');
        if (sup.list.where((x) => x.s('id') == of.s('id')).firstOrNull case final s?) supplier(s);
    }
  }

  void go(String t) {
    setState(() => tab = t);
    reload();
  }

  void reload() {
    for (final q in [sup, buys, orders, hints]) {
      q.reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    sup.use('/supply/suppliers');
    if (tab == 'buy') buys.use('/supply/purchases${qs({'storeId': session.storeId, 'from': p.from, 'to': p.to})}');
    if (tab == 'orders') orders.use('/supply/orders${qs({'storeId': session.storeId})}');
    if (tab == 'suggest') hints.use('/supply/suggestions${qs({'storeId': store.s('id'), 'days': days})}');
    return PageBody(title: 'Furnizimi', onRefresh: reload, actions: [if (manage) Btn('Prano mall', () => receive(), icon: LucideIcons.plus, kind: K.primary)], children: [
      if (manage) Seg(tab, const [('buy', 'Pranimet'), ('orders', 'Porositë'), ('suggest', 'Çfarë duhet porositur'), ('back', 'Kthimet'), ('sup', 'Distributorët dhe borxhet')], (v) => setState(() => tab = v)),
      ...switch (tab) { 'buy' => _buys(), 'orders' => _orders(), 'suggest' => _suggest(), 'back' => const [ReturnsList()], _ => _suppliers() },
    ]);
  }

  /// Distributorët e krijuar nga lista, derisa të vijë lista e re nga serveri.
  final _added = <(String, String)>[];
  List<(String, String)> get names => [for (final s in sup.list) (s.s('id'), s.s('name')), for (final a in _added) if (!sup.list.any((s) => s.s('id') == a.$1)) a];
  (String, Future<String?> Function()) get _addSupplier => ('+ Distributor i ri', supplierForm);

  /* ── Pranimet ── */
  List<Widget> _buys() => [
        PeriodPicker(p, (v) => setState(() => p = v)),
        Load(buys, () => Panel(flush: true, child: Tbl<J>(buys.list, [
              Col('Distributori', (r) => two(r.s('supplier'), '${fmtDate(r.sn('invoiceDate'))}, ${_inv(r)}${r.b('hasFile') ? ', me faturë' : ''}')), Col('Afati', (r) => fmtDate(r.sn('dueDate')), hide: true),
              Col('Totali', (r) => money(r.n('total')), right: true), Col('Statusi', _pay, right: true),
            ], onRow: purchase, empty: 'Asnjë pranim malli në këtë periudhë.'))),
      ];

  void purchase(J r) => modal<void>(context, '${r.s('supplier')}, ${_inv(r)}', wide: true, (m) => Fetch('/supply/purchases/${r.s('id')}', (context, q) => Load(q, () {
            final d = q.row!, file = d.sn('filename'), url = '/supply/purchases/${r.s('id')}/file';
            return Gap([
              Muted('${fmtDate(d.sn('invoiceDate'))}, ${d.s('store')}, pranoi ${d.s('createdByName')}${d.has('dueDate') ? ', afati i pagesës ${fmtDate(d.sn('dueDate'))}' : ''}${d.sn('note') == null ? '' : '. ${d.s('note')}'}', small: false),
              Tbl<J>(d.l('items'), [Col('Produkti', (i) => i.s('name')), Col('Skadon', (i) => fmtDate(i.sn('expiryDate')), hide: true), Col('Sasia', (i) => '${qty(i.n('qty'))} ${i.s('unit')}', right: true), Col('Çmimi', (i) => money(i.n('unitCost')), right: true), Col('Totali', (i) => money(euro(costLine(i.n('qty'), i.n('unitCost')))), right: true, hide: true)]),
              PL([('Paguar', money(d.n('paid')), 0), ('Totali', money(d.n('total')), 2)]),
              Wrap(spacing: 9, runSpacing: 9, crossAxisAlignment: WrapCrossAlignment.center, children: [
                if (file == null) const Muted('Nuk ka faturë të bashkëngjitur.') else Btn(file, () => api.download(url).then((b) => openDoc((name: file, bytes: b))).catchError(fail), icon: LucideIcons.paperclip),
                if (manage) _Task(file == null ? 'Bashkëngjit faturën' : 'Ndërro faturën', () async {
                  final f = await pickInvoice(m);
                  if (f == null) return;
                  await api.upload(url, f.name, f.bytes);
                  toast('Fatura u bashkëngjit.');
                  q.reload();
                  buys.reload();
                }),
              ]),
            ]);
          })));

  Widget _itemBlock(_Item i, bool priced, StateSetter set, VoidCallback remove, VoidCallback again) {
    final name = i.p.s('name');
    Widget field(String label, Widget w) => Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Muted(label), const SizedBox(height: 4), w]));
    return Column(key: ObjectKey(i), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(name, style: const TextStyle(fontWeight: FontWeight.w600))),
        Amount(money(euro(i.total))),
        IcoBtn(LucideIcons.x, 'Hiq: $name', () => set(remove)),
      ]),
      Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 9, children: [
        field('Sasia (${i.p.s('unit')})', Cell('Sasia: $name', i.q, (v) => set(() => i.q = v))),
        field('Blerja', Cell('Çmimi i blerjes: $name', i.c, (v) => set(() => i.c = v), dec: 4, weight: false)),
        if (priced) field('Shitja', Cell('Çmimi i shitjes: $name', i.sale, (v) => set(() => i.sale = v), dec: 2, weight: false)),
      ]),
      const SizedBox(height: 9),
      Row(children: [const Muted('Skadon'), const SizedBox(width: 9), DateField('Skadenca: $name', i.exp, (v) => set(() => i.exp = v), bare: true, clear: true), const Spacer(), if (i.exp.isNotEmpty) IcoBtn(LucideIcons.copyPlus, 'Skadencë tjetër: $name', again)]),
      const SizedBox(height: 9),
      const Divider(height: 1),
    ]);
  }

  Future<void> receive({J? order}) async {
    final List<J> products;
    try {
      products = J.list((await api.read('/products?storeId=${store.s('id')}')).data);
    } catch (e) {
      return fail(e);
    }
    if (!mounted) return;
    var list = products;
    final id = newId(), invoice = ctl(), note = ctl(), paid = ctl(), reg = TillRef(), priced = session.can('products.price'), sid = store.s('id');
    var supplier = order?.s('supplierId') ?? '', date = today(), due = '', method = 'cash';
    Doc? file;
    var learned = <Map<String, dynamic>>[];
    _Item item(J x, {String q = '1', double? c}) => _Item(x, q: q, c: _known(c ?? x.nn('costPrice')), sale: numText(x.n('salePrice')));
    final items = [if (order != null) for (final i in order.l('items')) for (final x in list) if (x.s('id') == i.s('productId')) item(x, q: numText(i.n('qty')), c: i.n('unitCost'))];
    _Item? row(J x) => items.where((i) => i.p.s('id') == x.s('id')).lastOrNull;
    // I njëjti produkt e rrit sasinë e rreshtit të tij; malli me peshë shkruhet me dorë.
    void step(J x, int by) {
      final i = row(x), n = round3((parseNum(i?.q ?? '') ?? 0) + by);
      if (i == null) {
        if (by > 0) items.add(item(x));
      } else if (n <= 0) {
        items.remove(i);
      } else if (!byWeight(x.s('unit'))) {
        i.q = numText(n);
      } else {
        toast('«${x.s('name')}» është tashmë në listë. Shkruani peshën.');
      }
    }

    await modal<void>(context, 'Prano mall në ${store.s('name')}', wide: true, (m) => Live(builder: (_, set) {
          /// Produkti i ri, ose null kur dritarja mbyllet.
          Future<J?> fresh({String? code, String? name}) async {
            final cats = await api.call('/categories').catchError((_) => []);
            if (!m.mounted) return null;
            String? made;
            await productForm(m, null, J.list(cats), () {}, code: code, title: name, created: (id) => made = id);
            if (made == null) return null;
            try {
              final l = J.list(await api.call('/products?storeId=$sid'));
              if (m.mounted) set(() => list = l);
              return l.where((x) => x.s('id') == made).firstOrNull;
            } catch (e) {
              fail(e);
              return null;
            }
          }

          Future<void> create([String? code]) async {
            final x = await fresh(code: code);
            if (x != null && m.mounted) set(() => step(x, 1));
          }

          Future<void> scan() async {
            final r = await readInvoiceFile(m, products: list, suppliers: [...sup.list, for (final a in _added) if (!sup.list.any((s) => s.s('id') == a.$1)) J({'id': a.$1, 'name': a.$2})], supplier: supplier, addSupplier: (n, t) => supplierForm(null, n, t),
                addProduct: session.can('products.manage') ? (n, b) => fresh(code: b.isEmpty ? null : b, name: n) : null);
            if (r == null || !m.mounted) return;
            set(() {
              supplier = r.supplier;
              invoice.text = r.number;
              (date, due) = (r.date, r.due);
              file = r.doc;
              learned = r.names;
              for (final x in r.rows) {
                items.add(item(x.product, q: numText(x.qty), c: x.cost)..billed = x.qty);
              }
            });
          }

          void again(_Item i) => set(() => items.insert(items.indexOf(i) + 1, _Item(i.p, c: i.c, sale: i.sale)));
          final total = items.fold(0, (a, i) => a + i.total), now = parseNum(paid.text) ?? 0;
          return FormBox(submit: 'Prano, ${money(euro(total))}', onSave: () async {
            if (items.isEmpty) throw const Fail('Shtoni së paku një produkt.');
            final rows = [];
            for (final i in items) {
              final q = parseNum(i.q), c = parseNum(i.c);
              if (q == null || q <= 0) throw Fail('Kontrolloni sasinë e «${i.p.s('name')}».');
              if (c == null || c < 0) throw Fail('Shkruani çmimin e blerjes për «${i.p.s('name')}», siç është në faturë.');
              rows.add({'productId': i.p.s('id'), 'qty': q, 'unitCost': c, 'expiryDate': i.exp.isEmpty ? null : i.exp, 'salePrice': priced && parseNum(i.sale) != i.p.nn('salePrice') ? parseNum(i.sale) : null});
            }
            final known = {for (final i in items) i.p.s('id'): i.p.nn('costPrice')};
            if (!await sure(m, [
              for (final i in items) if (i.exp.isNotEmpty && i.exp.compareTo(today()) <= 0) '«${i.p.s('name')}» ka skaduar më ${fmtDate(i.exp)}.',
              for (final i in items) if (known[i.p.s('id')] case final k? when k > 0 && (parseNum(i.c)! >= k * 2 || parseNum(i.c)! <= k / 2)) '«${i.p.s('name')}»: blerja ${money(parseNum(i.c))} është larg çmimit të zakonshëm ${money(k)}.',
              if (priced) for (final i in items) if (parseNum(i.sale) case final s? when s < parseNum(i.c)!) '«${i.p.s('name')}» do të shitet me humbje: shitja ${money(s)}, blerja ${money(parseNum(i.c))}.',
              for (final i in items) if (parseNum(i.q)! >= 1000) '«${i.p.s('name')}»: a janë vërtet ${qty(parseNum(i.q))} ${i.p.s('unit')}?',
              if (now > 0 && (method == 'till' || method == 'cash') && euro(total) > kCashLimit) '$kCashRule Fatura është ${money(euro(total))} dhe po e paguani me cash.',
              if (due.isNotEmpty && due.compareTo(date) < 0) 'Afati i borxhit është para datës së faturës.',
            ])) {
              return;
            }
            final pay = parseNum(paid.text) ?? 0, firm = names.where((x) => x.$1 == supplier).firstOrNull?.$2 ?? '';
            if (pay < 0 || cents(pay) > total) throw const Fail('Pagesa nuk mund të jetë më e madhe se fatura.');
            // Dallimi mes faturës dhe mallit që erdhi mbetet i shkruar te pranimi.
            final short = [for (final i in items) if (i.billed case final b? when b != parseNum(i.q)) '${i.p.s('name')}: fatura ${qty(b)}, erdhën ${qty(parseNum(i.q))}'], told = [if (note.text.trim().isNotEmpty) note.text.trim(), ...short].join('. ');
            Future<Map<String, dynamic>?> send(bool confirmed) => session.act('Pranim malli nga $firm', '/supply/purchases', {'id': id, 'confirmed': confirmed, 'storeId': sid, 'supplierId': supplier, 'orderId': order?.s('id'), 'invoiceNumber': orNull(invoice), 'invoiceDate': date, 'dueDate': due.isEmpty ? null : due, 'note': told.isEmpty ? null : told, 'items': rows, 'paidNow': parseNum(paid.text) ?? 0, 'payMethod': method, 'registerId': method == 'till' && now > 0 ? reg.id : null}, key: id, total: euro(total), queued: () {
              final by = <String, double>{};
              for (final x in rows) {
                by['${x['productId']}'] = (by['${x['productId']}'] ?? 0) + (x['qty'] as double);
              }
              session.patchStock(sid, by);
              session.patchField((p) => p == '/supply/suppliers', supplier, 'debt', euro(total - cents(pay)));
              if (order != null) {
                local.patchCached(session.uid, (p) => p.startsWith('/supply/orders?') || p == '/supply/orders', (l) => [for (final o in l as List) (o as Map)['id'] == order.s('id') ? {...o, 'status': 'received'} : o]);
                local.patchCached(session.uid, (p) => p == '/supply/orders/${order.s('id')}', (o) => {...o as Map, 'status': 'received'});
              }
            });
            Map<String, dynamic>? r;
            try {
              r = await send(false);
            } on ApiError catch (e) {
              if (e.code != 'duplicate_invoice' || !m.mounted) rethrow;
              if (!await sure(m, ['${e.message} Nëse e pranoni përsëri, stoku dhe borxhi shtohen dy herë.'], title: 'Fatura duket e përsëritur', submit: 'Prano përsëri')) return;
              r = await send(true);
            }
            // Pa internet fatura pret në pajisje dhe ngarkohet pas pranimit.
            if (r == null && file != null) offline.keep('/supply/purchases/$id/file', file!.name, file!.bytes, businessId: session.businessId, userId: session.uid);
            if (learned.isNotEmpty && supplier.isNotEmpty) await session.act('Emrat e faturës', '/supply/names', {'supplierId': supplier, 'rows': learned}).then((_) {}, onError: (_) {});
            if (r != null && file != null) await api.upload('/supply/purchases/$id/file', file!.name, file!.bytes).catchError((Object e) => toast('Malli u pranua, por fatura nuk u ngarkua: $e', bad: true));
            toast(said(r, 'Malli u fut në stok.'));
            if (m.mounted) Navigator.pop(m);
            reload();
          }, children: [
            if (order == null) Btn('Lexo nga fatura (PDF ose foto)', scan, icon: LucideIcons.scanText, kind: items.isEmpty ? K.primary : K.plain),
            Sel('Distributori', supplier, names, order != null ? null : (v) => set(() => supplier = v), required: true, add: order == null ? _addSupplier : null),
            Half(Txt('Nr. i faturës', invoice, plain: true)), Half(DateField('Data e faturës', date, (v) => set(() => date = v), last: today(1))),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: ProductSearch(list, (x) => set(() => step(x, 1)), count: (x) => switch (row(x)) { null => '0', final i => '${i.q} ${x.s('unit')}' }, step: (x, by) => set(() => step(x, by)), unknown: session.can('products.manage') ? create : null)),
              if (session.can('products.manage')) ...[const SizedBox(width: 8), Btn('I ri', create, icon: LucideIcons.plus)],
            ]),
            // Në telefon tabela del jashtë ekranit dhe fsheh emrin e produktit, prandaj çdo rresht bëhet bllok.
            if (m.phone && items.isNotEmpty) for (final i in [...items]) _itemBlock(i, priced, set, () => items.remove(i), () => again(i))
            else Tbl<_Item>([...items], [
              Col('Produkti', (i) => i.p.s('name'), w: 170), Col('Sasia', (i) => Cell('Sasia: ${i.p.s('name')}', i.q, (v) => set(() => i.q = v)), right: true, w: 110), Col('Blerja', (i) => Cell('Çmimi i blerjes: ${i.p.s('name')}', i.c, (v) => set(() => i.c = v), dec: 4, weight: false), right: true, w: 110),
              if (priced) Col('Shitja', (i) => Cell('Çmimi i shitjes: ${i.p.s('name')}', i.sale, (v) => set(() => i.sale = v), dec: 2, weight: false), right: true, w: 110), Col('Skadon', (i) => DateField('Skadenca: ${i.p.s('name')}', i.exp, (v) => set(() => i.exp = v), bare: true, clear: true), w: 172),
              Col('Totali', (i) => money(euro(i.total)), right: true), Col('', (i) => Row(mainAxisAlignment: MainAxisAlignment.end, children: [if (i.exp.isNotEmpty) IcoBtn(LucideIcons.copyPlus, 'Skadencë tjetër: ${i.p.s('name')}', () => again(i)), IcoBtn(LucideIcons.x, 'Hiq: ${i.p.s('name')}', () => set(() => items.remove(i)))]), w: 112),
            ], empty: 'Skanoni ose kërkoni produktet e faturës.'),
            Half(Txt('Paguhet tani', paid, number: true, placeholder: '0,00', hint: 'Mbetet borxh ${money(euro(total) - now)}', onChanged: (_) => set(() {}))), Half(DateField('Afati për borxhin', due, (v) => set(() => due = v), clear: true)),
            if (now > 0) Half(Sel('Mënyra e pagesës', method, kPay, (v) => set(() => method = v))), if (now > 0 && method == 'till') Half(TillField(sid, reg)),
            Txt('Shënim', note),
            Wrap(spacing: 9, runSpacing: 9, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Btn(file == null ? 'Bashkëngjit foto ose PDF të faturës' : 'Ndërro faturën', () async {
                final f = await pickInvoice(m);
                if (f != null) set(() => file = f);
              }, icon: LucideIcons.paperclip),
              if (file != null) Muted(file!.name),
            ]),
          ]);
        }));
  }

  /* ── Porositë ── */
  List<Widget> _orders() => [
        Align(alignment: Alignment.centerLeft, child: Btn('Porosi e re', newOrder, icon: LucideIcons.plus)),
        Load(orders, () => Panel(flush: true, child: Tbl<J>(orders.list, [
              Col('Nr.', (r) => '#${r.i('number')}', w: 82), Col('Distributori', (r) => two(r.s('supplier'), fmtDate(r.sn('createdAt')))), Col('Produkte', (r) => r.i('items'), right: true, hide: true), Col('Vlera', (r) => money(r.n('total')), right: true),
              Col('Statusi', (r) => Pill(_states[r.s('status')]!.$2, _states[r.s('status')]!.$1), right: true),
            ], onRow: order, empty: 'Asnjë porosi ende.'))),
      ];

  void order(J r) => modal<void>(context, 'Porosia #${r.i('number')}, ${r.s('supplier')}', (m) => Fetch('/supply/orders/${r.s('id')}', (context, q) => Load(q, () {
            final d = q.row!, open = d.s('status') == 'ordered';
            return Gap([
              Tbl<J>(d.l('items'), [Col('Produkti', (i) => i.s('name')), Col('Sasia', (i) => '${qty(i.n('qty'))} ${i.s('unit')}', right: true), Col('Çmimi', (i) => money(i.n('unitCost')), right: true)]),
              if (d.sn('note') case final n?) Muted(n, small: false),
              Wrap(alignment: WrapAlignment.end, spacing: 9, runSpacing: 9, children: [
                if (open) Btn('Anulo porosinë', () async {
                  if (!await ask(m, 'Anulo porosinë #${d.i('number')}', submit: 'Anulo porosinë', onOk: (_) => api.call('/supply/orders/${r.s('id')}/cancel', method: 'POST'))) return;
                  toast('Porosia u anulua.');
                  if (m.mounted) Navigator.pop(m);
                  orders.reload();
                }, kind: K.danger),
                Btn('Dërgo tekstin', () => sendOrder(context, d.i('number'), d.l('items')).catchError(fail)),
                if (open) Btn('Prano mallin', () {
                  Navigator.pop(m);
                  receive(order: d);
                }, kind: K.primary),
              ]),
            ]);
          })));

  void newOrder() {
    final note = ctl(), items = <_Item>[], key = newId();
    var sid = '', prices = <String, double>{};
    _Item? row(J x) => items.where((i) => i.p.s('id') == x.s('id')).firstOrNull;
    void step(J x, int by) {
      final i = row(x), n = round3((parseNum(i?.q ?? '') ?? 0) + by);
      if (i == null) {
        if (by > 0) items.add(_Item(x, c: _known(prices[x.s('id')] ?? x.nn('costPrice'))));
      } else if (n <= 0) {
        items.remove(i);
      } else {
        i.q = numText(n);
      }
    }

    modal<void>(context, 'Porosi e re', wide: true, (m) => Live(builder: (_, set) => FormBox(submit: 'Ruaj porosinë', onSave: () async {
          if (items.isEmpty) throw const Fail('Shtoni produkte.');
          if (items.any((i) => (parseNum(i.q) ?? 0) <= 0)) throw const Fail('Kontrolloni sasitë.');
          if (!await sure(m, [for (final i in items) if (parseNum(i.q)! >= 1000) '«${i.p.s('name')}»: a janë vërtet ${qty(parseNum(i.q))} ${i.p.s('unit')}?'])) return;
          final r = await session.act('Porosi te ${names.where((x) => x.$1 == sid).firstOrNull?.$2 ?? ''}', '/supply/orders', {'storeId': store.s('id'), 'supplierId': sid, 'note': orNull(note), 'items': [for (final i in items) {'productId': i.p.s('id'), 'qty': parseNum(i.q), 'unitCost': parseNum(i.c) ?? 0}]}, key: key, total: euro(items.fold(0, (a, i) => a + i.total)));
          toast(said(r, 'Porosia u ruajt.'));
          if (m.mounted) Navigator.pop(m);
          orders.reload();
        }, children: [
          Half(Sel('Distributori', sid, names, (v) {
            set(() => sid = v);
            api.read('/supply/suppliers/$v').then((r) => prices = {for (final c in J.of(r.data).l('catalog')) c.s('productId'): c.n('price')}).ignore();
          }, required: true, add: _addSupplier)),
          Half(Txt('Shënim', note)),
          Fetch('/products?storeId=${store.s('id')}', (_, q) => ProductSearch(q.list, (x) => set(() => step(x, 1)), count: (x) => switch (row(x)) { null => '0', final i => '${i.q} ${x.s('unit')}' }, step: (x, by) => set(() => step(x, by)))),
          Tbl<_Item>([...items], [
            Col('Produkti', (i) => two(i.p.s('name'), m.phone ? 'Stoku ${qty(i.p.n('qty'))}' : null)), Col('Stoku', (i) => qty(i.p.n('qty')), right: true, hide: true), Col('Sasia', (i) => Cell('Sasia: ${i.p.s('name')}', i.q, (v) => i.q = v), right: true, w: m.phone ? 92 : 110), Col('Çmimi', (i) => Cell('Çmimi: ${i.p.s('name')}', i.c, (v) => i.c = v, dec: 4, weight: false), right: true, w: m.phone ? 92 : 110),
            Col('', (i) => IcoBtn(LucideIcons.x, 'Hiq: ${i.p.s('name')}', () => set(() => items.remove(i))), w: 68),
          ], empty: 'Shtoni produktet.'),
        ])));
  }

  List<Widget> _suggest() => [
        Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [const Text('Stoku duhet të mjaftojë për'), SizedBox(width: 130, child: Sel('Ditët', days, [for (final d in [7, 14, 21, 30]) ('$d', '$d ditë')], (v) => setState(() => days = v), bare: true)), const Muted('Sipas shitjes mesatare të 4 javëve të fundit.')]),
        Load(hints, () {
          final groups = groupBy(hints.list, (s) => s.s('supplierId'));
          if (groups.isEmpty) return const Panel(child: Empty('Për momentin nuk ka nevojë për porosi.'));
          return Gap(by: 14, [
            for (final MapEntry(key: id, value: list) in groups.entries)
              Panel(flush: true, title: list.first.sn('supplier') ?? 'Pa distributor', actions: [
                if (id.isEmpty) SizedBox(width: 160, child: Sel('Distributori', loose, [('', 'Zgjidh…'), ...names], (v) => setState(() => loose = v), bare: true)),
                Btn('Krijo porosi', () => run(() async {
                      checkNumbers(ed.values);
                      final to = id.isEmpty ? loose : id;
                      final items = [for (final s in list) if ((parseNum(ed[s.s('productId')]) ?? (ed.containsKey(s.s('productId')) ? 0 : s.n('suggested'))) case final q when q > 0) {'productId': s.s('productId'), 'qty': q, 'unitCost': s.n('unitCost')}];
                      if (to.isEmpty) throw const Fail('Zgjidhni distributorin.');
                      if (items.isEmpty) throw const Fail('Asnjë sasi për porosi.');
                      await api.call('/supply/orders', body: {'storeId': store.s('id'), 'supplierId': to, 'items': items}, key: key);
                      key = newId();
                      toast('Porosia u krijua.');
                      go('orders');
                    }), small: true, kind: K.primary, busy: busy),
              ], child: Tbl<J>(list, [
                Col('Produkti', (s) => s.s('name')), Col('Stoku', (s) => Amount(qty(s.n('qty')), color: stockColor(context, s.n('qty'))), right: true), Col('Në ditë', (s) => qty((s.n('perDay') * 10).round() / 10), right: true, hide: true),
                Col('Porosit', (s) => Cell('Porosit: ${s.s('name')}', ed[s.s('productId')] ?? numText(s.n('suggested')), (v) => ed[s.s('productId')] = v), right: true, w: 112), Col('Çmimi', (s) => money(s.n('unitCost')), right: true, hide: true),
              ])),
          ]);
        }),
      ];

  /* ── Distributorët ── */
  List<Widget> _suppliers() {
    final l = sup.list;
    double sum(String k) => l.fold(0.0, (a, s) => a + s.n(k));
    return [
      Stats([Stat('Borxhi gjithsej', money(sum('debt'))), Stat('Me vonesë', money(sum('overdue')), bad: sum('overdue') > 0), Stat('Distributorë', l.length)]),
      if (manage) Wrap(spacing: 9, runSpacing: 9, children: [Btn('Distributor i ri', supplierForm, icon: LucideIcons.plus), Btn('Importo', () => importPeople(context, 'suppliers', sup.reload), icon: LucideIcons.upload)]),
      Load(sup, () => Panel(flush: true, child: Tbl<J>(l, [
            Col('Distributori', (s) => two(s.s('name'), [s.s('contact'), s.s('phone')].where((x) => x.isNotEmpty).join(', '))), Col('Blerja e fundit', (s) => fmtDate(s.sn('lastPurchase')), hide: true),
            Col('Me vonesë', (s) => s.n('overdue') > 0 ? Amount(money(s.n('overdue')), color: context.p.bad) : '—', right: true, hide: true), Col('Borxhi', (s) => Amount(money(s.n('debt')), bold: true), right: true),
          ], onRow: supplier, empty: 'Asnjë distributor ende.'))),
    ];
  }

  /// Kthen id-në e distributorit të ri, ose null kur dritarja mbyllet pa ruajtur.
  Future<String?> supplierForm([J? s, String name = '', String tax = '']) async {
    final key = newId();
    const fields = [('name', 'Emri', true), ('contact', 'Personi kontaktues', false), ('phone', 'Telefoni', false), ('email', 'Email', false), ('taxNumber', 'Nr. fiskal (NUI)', false), ('vatNumber', 'Nr. i TVSH-së', false), ('address', 'Adresa', true), ('note', 'Shënim', true)];
    final c = {for (final f in fields) f.$1: ctl(s?.s(f.$1) ?? (f.$1 == 'name' ? name : f.$1 == 'taxNumber' ? tax : null))};
    String? made;
    await modal<void>(context, s?.s('name') ?? 'Distributor i ri', (m) => FormBox(onSave: () async {
          final tax = c['taxNumber']!.text.trim(), same = tax.isEmpty ? null : sup.list.where((x) => x.s('id') != s?.s('id') && x.s('taxNumber') == tax).firstOrNull;
          if (!await sure(m, [if (same != null) 'Numri fiskal $tax i takon tashmë distributorit «${same.s('name')}».', if (sup.list.any((x) => x.s('id') != s?.s('id') && x.s('name').toLowerCase() == c['name']!.text.trim().toLowerCase())) 'Ekziston tashmë një distributor me këtë emër.'])) return;
          final r = await api.call('/supply/suppliers${s == null ? '' : '/${s.s('id')}'}', method: s == null ? 'POST' : 'PUT', body: {for (final e in c.entries) e.key: e.value.text.trim()}, key: s == null ? key : null).onError<NetworkError>((_, _) => throw const Fail('Distributori ruhet vetëm me lidhje me serverin.'));
          if (s == null) _added.add((made = J.of(r).s('id'), c['name']!.text.trim()));
          toast('U ruajt.');
          if (m.mounted) Navigator.pop(m);
          sup.reload();
        }, extra: s == null ? null : Btn('Fshi', () async {
          if (await ask(m, 'Fshi «${s.s('name')}»', text: 'Historia e blerjeve ruhet.', submit: 'Fshi', onOk: (_) => api.call('/supply/suppliers/${s.s('id')}', method: 'DELETE')) && m.mounted) {
            Navigator.pop(m);
            sup.reload();
          }
        }, kind: K.danger), children: [for (final (k, label, wide) in fields) if (wide) Txt(label, c[k]!, required: k == 'name') else Half(Txt(label, c[k]!, plain: k != 'contact'))]));
    return made;
  }

  void supplier(J s) {
    var t = 'inv';
    modal<void>(context, s.s('name'), wide: true, (m) => Live(builder: (_, set) => Fetch('/supply/suppliers/${s.s('id')}', (context, q) => Load(q, () {
              final d = q.row!;
              final now = sup.list.where((x) => x.s('id') == s.s('id')).firstOrNull ?? s;
              Future<void> paid() async {
                q.reload();
                try {
                  sup.data = (await api.read('/supply/suppliers')).data;
                } catch (e) {
                  fail(e);
                }
                if (m.mounted) set(() {});
                if (mounted) setState(() {});
                buys.reload();
              }

              void price(String id, String name, double v) {
                final c = ctl(numText(v));
                final url = '/supply/suppliers/${s.s('id')}/catalog';
                modal<void>(m, name, (n) => FormBox(onSave: () async {
                      await api.call(url, method: 'PUT', body: {'productId': id, 'price': parseNum(c.text)});
                      if (n.mounted) Navigator.pop(n);
                      q.reload();
                    }, extra: !d.l('catalog').any((x) => x.s('productId') == id) ? null : Btn('Hiq nga katalogu', () async {
                      try {
                        await api.call('$url/$id', method: 'DELETE');
                        if (n.mounted) Navigator.pop(n);
                        q.reload();
                      } catch (e) {
                        fail(e);
                      }
                    }, kind: K.danger), children: [Txt('Çmimi nga ${s.s('name')}', c, number: true, dec: 4, required: true, auto: true)]));
              }

              return Gap([
                Wrap(spacing: 9, runSpacing: 9, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  const Text('Borxhi'), Amount(money(now.n('debt')), bold: true, size: 20), const SizedBox(width: 16),
                  if (manage) Btn('Ndrysho të dhënat', () {
                    Navigator.pop(m);
                    supplierForm(now);
                  }),
                  if (manage) Btn('Kthe mall', () {
                    Navigator.pop(m);
                    giveBack(this.context, storeId: store.s('id'), supplier: s.s('id'), done: reload);
                  }),
                  if (payer && now.n('debt') > 0) Btn('Regjistro pagesë', () => pay(m, now, null, paid), kind: K.primary),
                ]),
                Seg(t, const [('inv', 'Faturat'), ('pay', 'Pagesat'), ('cat', 'Katalogu')], (v) => set(() => t = v)),
                if (t == 'inv')
                  Tbl<J>(d.l('purchases'), [
                    Col('Fatura', (p) => two(_inv(p), fmtDate(p.sn('invoiceDate')))), Col('Afati', (p) => fmtDate(p.sn('dueDate')), hide: true), Col('Totali', (p) => money(p.n('total')), right: true), Col('Statusi', _pay, right: true),
                    Col('', (p) => p.n('paid') < p.n('total') && payer ? Btn('Paguaj', () => pay(m, now, p, paid), small: true) : const SizedBox(), w: 104),
                  ], empty: 'Asnjë faturë.'),
                if (t == 'pay') Tbl<J>(d.l('payments'), [Col('Koha', (p) => fmtTime(p.sn('paidAt'))), Col('Mënyra', (p) => kMethods[p.s('method')]), Col('Shënim', (p) => p.sn('note') ?? '—', hide: true), Col('Kush', (p) => p.s('userName'), hide: true), Col('Shuma', (p) => money(p.n('amount')), right: true)], empty: 'Asnjë pagesë.'),
                if (t == 'cat' && manage) Fetch('/products', (_, l) => ProductSearch(l.list, (x) => price(x.s('id'), x.s('name'), x.n('costPrice')))),
                if (t == 'cat')
                  Tbl<J>(d.l('catalog'), [Col('Produkti', (c) => c.s('name')), Col('Përditësuar', (c) => fmtDate(c.sn('updatedAt')), hide: true), Col('Çmimi', (c) => money(c.n('price')), right: true)],
                      onRow: manage ? (c) => price(c.s('productId'), c.s('name'), c.n('price')) : null, empty: 'Katalogu plotësohet vetë gjatë pranimeve, ose shtoni produktet këtu.'),
              ]);
            }))));
  }

  void pay(BuildContext context, J s, J? p, Future<void> Function() done) {
    final id = newId(), sum = ctl(numText(p == null ? s.n('debt') : euro(cents(p.n('total')) - cents(p.n('paid'))))), note = ctl(), reg = TillRef();
    var method = 'cash';
    modal<void>(context, p == null ? 'Pagesë për ${s.s('name')}' : 'Paguaj faturën ${_inv(p)}', (m) => Live(builder: (_, set) => FormBox(submit: 'Regjistro pagesën', onSave: () async {
          final n = parseNum(sum.text) ?? 0, max = p == null ? s.n('debt') : euro(cents(p.n('total')) - cents(p.n('paid')));
          if (n <= 0 || cents(n) > cents(max)) throw Fail('Shuma duhet të jetë deri në ${money(max)}.');
          if (!await sure(m, [if ((method == 'till' || method == 'cash') && (n > kCashLimit || (p?.n('total') ?? 0) > kCashLimit)) '$kCashRule Po e paguani me cash.'])) return;
          final r = await session.act('Pagesë për ${s.s('name')}', '/supply/payments', {'id': id, 'supplierId': s.s('id'), 'purchaseId': p?.s('id'), 'storeId': store.s('id'), 'amount': n, 'method': method, 'registerId': method == 'till' ? reg.id : null, 'note': orNull(note)}, key: id, total: n, queued: () {
            session.patchField((u) => u == '/supply/suppliers', s.s('id'), 'debt', -n);
            local.patchCached(session.uid, (u) => u == '/supply/suppliers/${s.s('id')}', (d) => {
                  ...d as Map, if (p != null) 'purchases': [for (final x in d['purchases'] as List) (x as Map)['id'] == p.s('id') ? {...x, 'paid': euro(cents(p.n('paid')) + cents(n))} : x],
                  'payments': [{'paidAt': DateTime.now().toUtc().toIso8601String(), 'method': method, 'note': 'Pret internetin', 'userName': session.me.s('name'), 'amount': n}, ...d['payments'] as List],
                });
          });
          toast(said(r, 'Pagesa u regjistrua.'));
          if (m.mounted) Navigator.pop(m);
          await done();
        }, children: [
          Half(Txt('Shuma', sum, number: true, required: true, auto: true, hint: p == null ? 'Mbulon faturat më të vjetra me radhë' : null)), Half(Sel('Mënyra', method, kPay, (v) => set(() => method = v))),
          if (method == 'till') TillField(store.s('id'), reg), Txt('Shënim', note),
        ])));
  }
}

/// Porosia si mesazh: në telefon zgjidhet WhatsApp, Viber ose tjetër; në kompjuter teksti kopjohet.
/// Nëse mesazhi u dërgua vërtet, programi nuk e di.
Future<void> sendOrder(BuildContext context, int? number, List<J> items) async {
  final text = 'Porosi nga ${session.business.s('name')}${number == null ? '' : ' (#$number)'}:\n${items.map((i) => '- ${i.s('name')}: ${qty(i.n('qty'))} ${i.s('unit')}').join('\n')}';
  if (isPhoneOs) {
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(ShareParams(text: text, sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size));
  } else {
    await Clipboard.setData(ClipboardData(text: text));
    toast('Teksti i porosisë u kopjua, ngjiteni në mesazh.');
  }
}

/// Porosia e gatshme: sasitë nga shitjet, një porosi për secilin distributor. [product]: vetëm ai produkt.
Future<void> readyOrder(BuildContext context, {J? product}) => modal<void>(context, product == null ? 'Porosia e gatshme' : 'Porosit «${product.s('name')}»', wide: true, (_) => _ReadyOrder(product));

class _ReadyOrder extends StatefulWidget {
  const _ReadyOrder(this.product);
  final J? product;
  @override
  State<_ReadyOrder> createState() => _ReadyOrderState();
}

class _ReadyOrderState extends State<_ReadyOrder> with Queries, Busy {
  late final hints = query(), sup = query();
  late String sid = session.store.s('id');
  String days = '14';
  final ed = <String, String>{}, to = <String, String>{}, keys = <String, String>{}, saved = <String>{};

  double amount(J s) => ed.containsKey(s.s('productId')) ? parseNum(ed[s.s('productId')]) ?? 0 : max(0, s.n('suggested'));

  Future<void> save(String id, List<J> list, bool send) => run(() async {
        checkNumbers([for (final s in list) ?ed[s.s('productId')]]);
        final supplier = id.isEmpty ? to[''] ?? '' : id, name = sup.list.where((x) => x.s('id') == supplier).firstOrNull?.s('name') ?? list.first.s('supplier');
        final rows = [for (final s in list) if (amount(s) > 0) J({...s.m, 'qty': amount(s)})];
        if (supplier.isEmpty) throw const Fail('Zgjidhni distributorin.');
        if (rows.isEmpty) throw const Fail('Shkruani sasinë për së paku një produkt.');
        if (!await sure(context, [for (final r in rows) if (r.n('qty') >= 1000) '«${r.s('name')}»: a janë vërtet ${qty(r.n('qty'))} ${r.s('unit')}?'])) return;
        final r = await session.act('Porosi te $name', '/supply/orders', {'storeId': sid, 'supplierId': supplier, 'items': [for (final x in rows) {'productId': x.s('productId'), 'qty': x.n('qty'), 'unitCost': x.n('unitCost')}]}, key: keys[id] ??= newId());
        toast(said(r, 'Porosia u ruajt.'));
        offline.sent.value++;
        if (!mounted) return;
        setState(() => saved.add(id));
        final groups = groupBy(hints.list, (s) => s.s('supplierId'));
        if (send) await sendOrder(context, (r?['number'] as num?)?.toInt(), rows);
        if (mounted && groups.keys.every(saved.contains)) Navigator.pop(context);
      });

  @override
  Widget build(BuildContext context) {
    // Pas ruajtjes lista mbetet ashtu si u pa: serveri nuk i propozon më produktet e porositura.
    if (saved.isEmpty) hints.use('/supply/suggestions${qs({'storeId': sid, 'days': days, 'productId': widget.product?.s('id')})}');
    sup.use('/supply/suppliers');
    final names = [for (final s in sup.list) (s.s('id'), s.s('name'))];
    return Gap(by: 14, [
      Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (session.stores.length > 1) SizedBox(width: 200, child: Sel('Pika', sid, [for (final s in session.stores) (s.s('id'), s.s('name'))], saved.isNotEmpty ? null : (v) => setState(() {
              sid = v;
              ed.clear();
            }), bare: true)),
        const Text('Të mjaftojë për'), SizedBox(width: 120, child: Sel('Ditët', days, [for (final d in [7, 14, 21, 30]) ('$d', '$d ditë')], saved.isNotEmpty ? null : (v) => setState(() {
              days = v;
              ed.clear();
            }), bare: true)),
      ]),
      Load(hints, () {
        final groups = groupBy(hints.list, (s) => s.s('supplierId'));
        if (groups.isEmpty) return const Empty('Për momentin nuk ka nevojë për porosi.');
        return Gap(by: 14, [
          for (final MapEntry(key: id, value: list) in groups.entries)
            if (saved.contains(id)) Row(children: [Pill('${list.first.sn('supplier') ?? sup.list.where((x) => x.s('id') == to[id]).firstOrNull?.s('name') ?? 'Porosia'}: u ruajt', Tone.good)])
            else Panel(flush: true, title: list.first.sn('supplier') ?? 'Pa distributor', actions: [
              if (id.isEmpty) SizedBox(width: 190, child: Sel('Distributori', to[''] ?? '', [('', 'Zgjidh distributorin…'), ...names], (v) => setState(() => to[''] = v), bare: true)),
            ], child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Tbl<J>(list, [
                Col('Produkti', (s) => two(s.s('name'), 'ka ${qty(s.n('qty'))} ${s.s('unit')}${s.n('minStock') > 0 ? ', minimumi ${qty(s.n('minStock'))}' : ''}')),
                Col('Në ditë', (s) => qty((s.n('perDay') * 10).round() / 10), right: true, hide: true),
                Col('Porosit', (s) => Cell('Porosit: ${s.s('name')}', ed[s.s('productId')] ?? numText(max(0, s.n('suggested'))), (v) => ed[s.s('productId')] = v), right: true, w: 112),
                Col('Çmimi', (s) => money(s.n('unitCost')), right: true, hide: true),
              ]),
              Padding(padding: const EdgeInsets.all(12), child: Wrap(alignment: WrapAlignment.end, spacing: 9, runSpacing: 9, children: [
                Btn('Vetëm ruaj', busy ? null : () => save(id, list, false)),
                Btn('Ruaj dhe dërgo', () => save(id, list, true), icon: LucideIcons.send, kind: K.primary, busy: busy),
              ])),
            ])),
          const Muted('Sasitë i propozon programi nga shitjet e 4 javëve të fundit. Ju i ndryshoni dhe vendosni.'),
        ]);
      }),
    ]);
  }
}

/// Buton që tregon se puna po vazhdon.
class _Task extends StatefulWidget {
  const _Task(this.label, this.f);
  final String label;
  final Future<void> Function() f;
  @override
  State<_Task> createState() => _TaskState();
}

class _TaskState extends State<_Task> with Busy {
  @override
  Widget build(BuildContext context) => Btn(widget.label, () => run(widget.f), busy: busy);
}

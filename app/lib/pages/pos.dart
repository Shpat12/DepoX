import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../core/api.dart';
import '../core/barcode.dart';
import '../core/coupon.dart';
import '../core/dates.dart';
import '../core/fiscal.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/papers.dart';
import '../core/session.dart';
import '../lock.dart';
import '../main.dart';
import '../scanner.dart';
import '../theme.dart';
import '../ui.dart';
import 'business.dart';
import 'buyer.dart';
import 'fiscal.dart' show refusedCoupons;
import 'paper.dart';
import 'shifts.dart';

const _uuid = Uuid();
String newId() => _uuid.v4();
bool byWeight(String unit) => const {'kg', 'l', 'm'}.contains(unit.toLowerCase());

/// Një rresht i shportës.
class Line {
  const Line({required this.id, required this.name, required this.unit, required this.price, required this.vat, required this.qty, this.pct = 0, this.fixed = false});
  Line.of(J j) : id = j.s('id'), name = j.s('name'), unit = j.s('unit'), price = j.n('price'), vat = j.n('vat'), qty = j.n('qty'), pct = j.n('pct'), fixed = j.b('fixed');
  final String id, name, unit;
  final double price, vat, qty, pct;

  /// Çmimi i profaturës: nuk e ndryshon katalogu.
  final bool fixed;
  int get gross => lineGross(price, qty);
  int get disc => (gross * pct / 100).round();
  int get net => gross - disc;
  Line copy({double? qty, double? price, double? pct}) => Line(id: id, name: name, unit: unit, price: price ?? this.price, vat: vat, qty: qty ?? this.qty, pct: pct ?? this.pct, fixed: fixed);
  Map<String, dynamic> json() => {'id': id, 'name': name, 'unit': unit, 'price': price, 'vat': vat, 'qty': qty, 'pct': pct, if (fixed) 'fixed': true};
}

/// Shuma që duhet ta lexojë klienti. Madhësia del nga gjerësia e shportës, që shifrat të jenë 10–13 mm në ekranet e arkave,
/// dhe nga lartësia, që lista e produkteve të mos humbë vendin. Te Cilësimet zgjidhet më e vogël ose më e madhe.
double sumSize(double width, double height, {bool phone = false, String? pick}) {
  final auto = phone ? (width * .122).clamp(40.0, 50.0) : (width * .14).clamp(44.0, 64.0);
  return min(auto, max(38, height * .085)) * (const {'s': .8, 'l': 1.2, 'xl': 1.4}[pick] ?? 1);
}

/// Shiriti i verdhë: fjala dhe shuma. Shuma e gjatë zvogëlohet, nuk pritet.
class SumBar extends StatelessWidget {
  const SumBar(this.label, this.value, this.size, {super.key, this.valueKey});
  final String label, value;
  final double size;
  final Key? valueKey;
  @override
  Widget build(BuildContext context) => Container(
        color: Pal.tag, height: size * 1.55, padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [
          Text(label, style: TextStyle(color: Pal.tagInk, fontSize: max(16, size * .36), fontWeight: FontWeight.w700)),
          const SizedBox(width: 12),
          Expanded(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: Amount(value, key: valueKey, bold: true, size: size, color: Pal.tagInk))),
        ]),
      );
}

/// Shitja e sapokryer, në ekran derisa të fillojë tjetra: klienti e sheh vetë kusurin.
typedef Paid = ({String how, double total, double? given, double change, Map<String, dynamic> receipt});

class PosPage extends StatefulWidget {
  const PosPage({super.key});
  @override
  State<PosPage> createState() => _PosPageState();
}

class _PosPageState extends State<PosPage> with Wishes {
  @override
  String get wishPage => 'pos';

  /// Pas kutisë fusha e skanimit është përsëri gati.
  @override
  void take(String what, J of) {
    if (!isPhoneOs) focus.requestFocus();
    if (what == 'repeat' || what == 'proforma') unawaited(_wanted(what, of));
  }

  /// Nga kartela e biznesit: shporta mbushet me blerjen e fundit ose me profaturën.
  Future<void> _wanted(String what, J of) async {
    try {
      final d = what == 'proforma' ? null : J.of(await api.call('/pos/buyers/${of.s('id')}')), form = what == 'proforma' ? of.j('proforma') : null;
      for (var i = 0; cat == null && i < 50; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (!mounted || cat == null) return;
      final items = form?.l('items') ?? (d!.has('last') ? d.j('last').l('items') : const <J>[]);
      if (items.isEmpty) return toast('Ky biznes nuk ka blerë ende asgjë.');
      _keepBuyer(of);
      await _fill(of, items, form);
    } catch (e) {
      fail(e);
    }
  }

  Map<String, dynamic>? cat;
  Map<String, J> codes = {}, scales = {};
  List<J> products = [];
  Object? error;
  List<Line> lines = [for (final x in J.list(local.json(session.own('cart')))) Line.of(x)];
  List<J> held = J.list(local.json(session.own('held')));
  String chip = 'quick';
  bool sheet = false, hadQueue = false;
  Paid? paid;
  final search = TextEditingController(), focus = FocusNode(), cart = ValueNotifier(0);
  late final Timer timer, coupons;
  final store = session.store;
  String get storeId => store.s('id');
  J? get last => local.json(session.own('lastReceipt')) == null ? null : J.of(local.json(session.own('lastReceipt')));

  @override
  void initState() {
    super.initState();
    api.online.addListener(_online);
    final saved = local.catalog(storeId);
    if (saved != null) _use(J.of(saved).m);
    load();
    timer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (api.online.value) load();
    });
    // Sa kohë presin kuponë, shiriti «OFFLINE» largohet sapo ata të dërgohen.
    coupons = Timer.periodic(const Duration(seconds: 6), (_) {
      if (api.online.value && (fiscalNet.value.waiting > 0 || fiscalNet.value.down)) unawaited(lookCoupons(storeId));
    });
    hadQueue = offline.waiting(session.businessId);
    offline.addListener(_queue);
    lan.changed.addListener(_others);
    offline.sent.addListener(load);
    FocusManager.instance.addEarlyKeyEventHandler(_key);
  }

  @override
  void dispose() {
    timer.cancel();
    coupons.cancel();
    api.online.removeListener(_online);
    offline.removeListener(_queue);
    lan.changed.removeListener(_others);
    offline.sent.removeListener(load);
    FocusManager.instance.removeEarlyKeyEventHandler(_key);
    search.dispose();
    focus.dispose();
    cart.dispose();
    super.dispose();
  }

  // Një pajisje tjetër në rrjet shiti, hapi arkën ose ndryshoi çmimin.
  void _others() {
    final c = local.catalog(storeId);
    if (c == null || cat == null || !mounted) return;
    setState(() => _use(J.of(c).m));
    _reprice();
  }

  void _online() {
    if (api.online.value && cat == null) load();
  }

  // Pasi radha dërgohet, turni dhe stoku merren përsëri nga serveri.
  void _queue() {
    final now = offline.waiting(session.businessId);
    if (hadQueue && !now) load();
    hadQueue = now;
  }

  void _use(Map<String, dynamic> c) {
    cat = c;
    products = J(c).l('products');
    codes = {for (final p in products) for (final b in p.ss('barcodes')) b: p};
    scales = {for (final p in products) if (int.tryParse(p.s('scaleCode')) case final n?) '$n': p};
  }

  void _patch(Map<String, dynamic> c, {bool fresh = false}) {
    local.setCatalog(storeId, c, fresh: fresh);
    if (mounted) setState(() => _use(c));
  }

  Future<void> load() async {
    try {
      final c = (await api.call('/pos/catalog?storeId=$storeId') as Map).cast<String, dynamic>();
      if (!mounted) return;
      error = null;
      // Derisa hapja ose mbyllja e arkës pret të dërgohet, turni mbahet nga kopja lokale.
      _patch(offline.overlay(c, session.businessId), fresh: true);
      _reprice();
      if (reg case final r? when fiscalState(r) == FiscalState.ready) unawaited(lookCoupons(storeId));
    } catch (e) {
      if (!mounted) return;
      setState(() => error = e);
      if (e is! NetworkError && cat != null) fail(e);
    }
  }

  // Kur katalogu sjell çmim të ri, shporta e hapur e merr atë.
  void _reprice() {
    final price = {for (final p in products) p.s('id'): p.n('salePrice')};
    if (!lines.any((l) => !l.fixed && price[l.id] != null && price[l.id] != l.price)) return;
    setLines([for (final l in lines) l.fixed ? l : l.copy(price: price[l.id])]);
    toast('Çmimet në shportë u përditësuan sipas katalogut.');
  }

  /// Një artikull ka një rresht: çmimi i fundit vlen për të gjithë sasinë.
  static List<Line> _joined(List<Line> l) {
    final out = <String, Line>{};
    for (final x in l) {
      final old = out[x.id];
      out[x.id] = old == null ? x : old.copy(qty: round3(old.qty + x.qty), price: old.fixed ? old.price : x.price);
    }
    return out.length == l.length ? l : [...out.values];
  }

  void setLines(List<Line> l) {
    l = _joined(l);
    local.setJson(session.own('cart'), [for (final x in l) x.json()]);
    if (!mounted) return;
    setState(() {
      lines = l;
      if (l.isNotEmpty) paid = null;
    });
    if (l.isEmpty) local.set(session.own('deal'), null);
    cart.value++;
  }

  void setHeld(List<Map<String, dynamic>> h) {
    local.setJson(session.own('held'), h);
    setState(() => held = J.list(h));
  }

  J? get reg {
    final rs = J(cat!).l('registers'), id = local.get('register:$storeId');
    return rs.where((r) => r.s('id') == id).firstOrNull ?? (rs.length == 1 ? rs.first : null);
  }

  int get total => lines.fold(0, (a, l) => a + l.net);
  int get discount => lines.fold(0, (a, l) => a + l.disc);

  bool _asking = false;

  /// Kontrolli para pagesës: stoku sipas rregullit të biznesit dhe sasitë që duken gabim shkrimi.
  Future<bool> _checked() async {
    if (_asking) return false;
    if (_blocked(reg!)) {
      toast('Kjo pajisje nuk është regjistruar për kupon fiskal, prandaj nuk mund të shesë.', bad: true);
      return false;
    }
    final rule = session.business.sn('stockPolicy') ?? 'warn', have = {for (final p in products) p.s('id'): p.n('qty')}, sum = <String, double>{};
    for (final l in lines) {
      sum[l.id] = round3((sum[l.id] ?? 0) + l.qty);
    }
    final by = {for (final l in lines) l.id: l};
    final short = [
      if (rule != 'allow')
        for (final e in sum.entries)
          if (have[e.key] case final h? when e.value > h) '«${by[e.key]!.name}»: ${h > 0 ? 'në stok ka vetëm ${qty(h)} ${by[e.key]!.unit}' : 'nuk ka në stok'}, po shisni ${qty(e.value)}.',
    ];
    _asking = true;
    try {
      if (rule == 'block' && short.isNotEmpty) {
        await modal<void>(context, 'Nuk ka mjaft stok', (m) => Gap([
              Text(short.join('\n')), const Muted('Zvogëloni sasinë, ose regjistroni pranimin e mallit që mungon.', small: false),
              Align(alignment: Alignment.centerRight, child: Btn('Kthehu te shporta', () => Navigator.pop(m), kind: K.primary)),
            ]));
        return false;
      }
      return await sure(context, [
        ...short,
        for (final l in lines) if (l.qty >= (byWeight(l.unit) ? 30 : 50)) '«${l.name}»: a janë vërtet ${qty(l.qty)} ${l.unit}? Gjithsej ${money(euro(l.net))}.',
        if (total + discount > 0 && discount * 2 >= total + discount) 'Zbritja është ${money(euro(discount))}, gjysma e çmimit ose më shumë.',
        for (final l in lines) if (l.price == 0) '«${l.name}» shitet me 0,00 €.',
      ]) && mounted;
    } finally {
      _asking = false;
    }
  }

  void add(J p, double q) {
    if (q > 9999) return toast('Sasia ${qty(q)} është shumë e madhe.', bad: true);
    if (!byWeight(p.s('unit')) && q != q.roundToDouble()) return toast('«${p.s('name')}» shitet me ${p.s('unit')} të plota.', bad: true);
    final i = lines.indexWhere((l) => l.id == p.s('id'));
    if (i < 0) return setLines([...lines, Line(id: p.s('id'), name: p.s('name'), unit: p.s('unit'), price: p.n('salePrice'), vat: p.n('vatRate'), qty: q)]);
    final l = lines[i].copy(qty: round3(lines[i].qty + q), price: lines[i].fixed ? null : p.n('salePrice'));
    setLines([for (final x in lines) if (x != lines[i]) x, l]);
  }

  Future<void> pick(J p, [double q = 1]) async {
    if (!byWeight(p.s('unit')) || q != 1) return add(p, q);
    final n = await _qty(p.s('name'), p.s('unit'), p.n('salePrice'), null);
    if (n != null) add(p, n);
  }

  bool enter(String raw, {bool camera = false}) {
    if (raw.trim().isEmpty) return false;
    final (qty: q, :code) = parseScan(raw);
    if (q <= 0) return false;
    if (codes[code] ?? codes[twinCode(code)] case final p?) {
      pick(p, q);
      return true;
    }
    if (parseScale(code) case final s?) {
      if (scales[s.scaleCode] case final p?) {
        final price = p.n('salePrice');
        final w = local.get('scaleMode') == 'price' ? s.value / 100 / (price == 0 ? 1 : price) : s.value / 1000;
        add(p, max(.001, round3(w)));
        return true;
      }
    }
    if (!camera && !RegExp(r'^\d{6,}$').hasMatch(code)) {
      final s = code.toLowerCase();
      final hit = products.where((p) => p.s('name').toLowerCase().startsWith(s)).firstOrNull ?? products.where((p) => p.s('name').toLowerCase().contains(s)).firstOrNull;
      if (hit != null) {
        pick(hit, q);
        return true;
      }
    }
    // Te kamera mesazhi del nën pamjen e saj.
    if (!camera) toast('«$code» nuk u gjet në katalog.', bad: true);
    return false;
  }

  void submit() {
    if (enter(search.text)) {
      search.clear();
    } else {
      search.selection = TextSelection(baseOffset: 0, extentOffset: search.text.length);
    }
    setState(() {});
    if (focus.hasFocus || !isPhoneOs) focus.requestFocus();
  }

  /// Skaneri fizik shkruan si tastierë. Kur asnjë fushë nuk është e zgjedhur, shkronjat dhe Enter-in i merr arka vetë,
  /// që kodi të mos shtypë butonin e fundit të prekur.
  KeyEventResult _key(KeyEvent e) {
    if (e is KeyUpEvent || lock.locked || !mounted || cat == null || reg?.sn('shiftId') == null || ModalRoute.of(context)?.isCurrent != true) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.f2) {
      focus.requestFocus();
      search.selection = TextSelection(baseOffset: 0, extentOffset: search.text.length);
      return KeyEventResult.handled;
    }
    if ((k == LogicalKeyboardKey.f8 || k == LogicalKeyboardKey.f9) && lines.isNotEmpty) {
      if (e is KeyDownEvent) k == LogicalKeyboardKey.f8 ? cash() : card();
      return KeyEventResult.handled;
    }
    final at = FocusManager.instance.primaryFocus?.context;
    if (at != null && (at.widget is EditableText || at.findAncestorWidgetOfExactType<EditableText>() != null)) return KeyEventResult.ignored;
    final hk = HardwareKeyboard.instance;
    if (hk.isControlPressed || hk.isMetaPressed || hk.isAltPressed) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      if (search.text.isEmpty) return KeyEventResult.ignored;
      submit();
      return KeyEventResult.handled;
    }
    final ch = e.character;
    if (ch == null || ch.isEmpty || ch.codeUnitAt(0) < 32 || ch.codeUnitAt(0) == 127 || (ch == ' ' && search.text.isEmpty)) return KeyEventResult.ignored;
    setState(() => search.text += ch);
    return KeyEventResult.handled;
  }

  /* ── Pagesa ── */
  Future<void> finish(List<Map<String, dynamic>> payments, {double? tendered, J? customer, required bool print, Deal? deal}) async {
    final r = reg!, sold = lines, moment = api.now, at = moment.toUtc().toIso8601String(), sum = euro(total);
    final group = {for (final p in products) p.s('id'): p};
    final items = [for (final l in sold) {'productId': l.id, 'name': l.name, 'qty': l.qty, 'unit': l.unit, 'unitPrice': l.price, 'discount': euro(l.disc), 'total': euro(l.net), 'vatRate': l.vat, 'category': group[l.id]?.sn('category'), 'fiscalCode': group[l.id]?.sn('fiscalCode')}];
    // Kuponi fiskal nënshkruhet këtu, në arkë, edhe pa internet; serveri ia dërgon ATK-së.
    // Biznesi merr faturë tatimore në vend të kuponit.
    final coupon = deal == null && total > 0 && fiscalState(r) == FiscalState.ready
        ? fiscal.issue(r.s('id'), kSale, items: J.list(items), payments: J.list(payments), operator: operatorId(), registered: session.business.b('vatRegistered'), at: moment, printed: print)
        : null;
    int? number;
    J? answer;
    final form = J.of(local.json(session.own('deal')) ?? const {}), paidFor = deal != null && form.s('buyer') == deal.buyer.s('id') ? form.sn('proforma') : null;
    try {
      number = await offline.sell(
        {
          'id': newId(), 'registerId': r.s('id'), 'shiftId': r.s('shiftId'), 'customerId': customer?.s('id'), 'soldBy': session.me.s('id'), 'soldAt': at,
          'items': [for (final l in sold) {'productId': l.id, 'qty': l.qty, 'unitPrice': l.price, 'discount': euro(l.disc)}], 'payments': payments, 'tendered': tendered, 'fiscal': coupon,
          if (deal != null) ...{'doc': deal.doc, 'dueDate': deal.pay == 'credit' ? deal.due : null, 'proformaId': paidFor},
        },
        served: (r) => answer = J.of(r),
        businessId: session.businessId, userId: session.uid, userName: session.me.s('name'), total: sum,
        clearCart: () => local.set(session.own('cart'), null), restoreCart: () => local.setJson(session.own('cart'), [for (final x in sold) x.json()]),
      );
    } on ApiError catch (e) {
      if (e.code == 'price_changed') unawaited(load());
      rethrow;
    }
    final receipt = <String, dynamic>{
      'number': number, 'storeId': storeId, 'soldAt': at, 'cashier': session.me.s('name'), 'staffNo': session.me.sn('staffNo'), 'customer': customer?.s('name'), 'discount': euro(sold.fold(0, (a, l) => a + l.disc)), 'total': sum, 'tendered': tendered, 'payments': payments, 'items': items,
      if (deal != null) ...{'doc': deal.doc, 'buyer': deal.buyer.m, 'invoiceId': answer?.has('invoice') == true ? answer!.j('invoice').s('id') : null, 'invoice': answer?.has('invoice') == true ? answer!.j('invoice').s('number') : null, 'deliveryNo': answer?.sn('deliveryNo')},
      if (coupon != null) 'paper': print,
      if (coupon != null) 'fiscal': {...coupon, 'status': 'pending', 'offline': number == null}..remove('details')..remove('signature'),
    };
    local.setJson(session.own('lastReceipt'), receipt);
    final used = <String, double>{};
    for (final l in sold) {
      used[l.id] = (used[l.id] ?? 0) + l.qty;
    }
    final credit = payments.where((p) => p['method'] == 'credit').fold(0.0, (a, p) => a + (p['amount'] as double));
    final c = {...cat!};
    c['products'] = [for (final p in products) used[p.s('id')] == null ? p.m : {...p.m, 'qty': round3(p.n('qty') - used[p.s('id')]!)}];
    if (credit > 0) c['customers'] = [for (final x in J(c).l('customers')) x.s('id') == customer!.s('id') ? {...x.m, 'balance': x.n('balance') + credit} : x.m];
    lines = [];
    local.set(session.own('deal'), null);
    sheet = false;
    search.clear();
    _patch(c);
    final cash = payments.where((p) => p['method'] == 'cash').fold(0.0, (a, p) => a + (p['amount'] as double));
    final change = tendered == null ? 0 : cents(tendered) - cents(cash);
    setState(() => paid = (how: payments.isEmpty ? 'cash' : payments.first['method'] as String, total: sum, given: change > 0 ? tendered : null, change: euro(change), receipt: receipt));
    toast('${number == null ? 'U ruajt në pajisje, dërgohet kur të kthehet interneti' : 'Shitja #$number u regjistrua'}${receipt['invoice'] != null ? ' · Fatura ${receipt['invoice']}' : receipt['deliveryNo'] != null ? ' · Fletëdërgesa ${receipt['deliveryNo']}' : ''}${change > 0 ? ' · Kusuri ${money(euro(change))}' : ''}${print && coupon == null && deal == null ? ' · Po printohet fatura' : ''}');
    if (deal != null) {
      if (print) unawaited(_paper(J(receipt)));
      if (cash > 0 && printer.network && local.flag('drawer')) unawaited(printer.openDrawer().catchError(fail));
    } else if (print && coupon == null) {
      unawaited(_print(J(receipt), drawer: cash > 0));
    } else if (cash > 0 && printer.network && local.flag('drawer')) {
      unawaited(printer.openDrawer().catchError(fail));
    }
    if (coupon != null) unawaited(_deliver(receipt, print: print));
  }

  /// Së pari ATK-ja, pastaj printeri. Sirtari dhe kusuri nuk e presin përgjigjen, dhe shporta tjetër mund të fillojë.
  Future<void> _deliver(Map<String, dynamic> receipt, {required bool print}) async {
    final c = receipt['fiscal'] as Map<String, dynamic>;
    if (c['offline'] != true) await _send(receipt);
    if (c['status'] == 'failed') return;
    if (print) return _print(J(receipt), first: true);
    // Klienti u pajtua ta marrë pa letër: e skanon nga ekrani. Kur arka ka nisur shportën tjetër, hapet me butonin te «Shitjet».
    if (mounted && lines.isEmpty && identical(paid?.receipt, receipt)) await showCoupon(context, J(receipt), J(c));
  }

  /// Letra e biznesit: fatura A4 ose fletëdërgesa. Pa internet nuk ka ende numër.
  Future<void> _paper(J r) async {
    try {
      if (r.has('invoiceId')) return await printer.printDoc((await loadInvoice(r.s('invoiceId'))).j('doc'), session.businessId);
      if (r.has('deliveryNo')) return await printDelivery(r, r.j('buyer'));
      toast('Numri vjen kur të kthehet interneti. Pastaj printohet te «Shitjet».');
    } catch (e) {
      fail(e);
    }
  }

  Future<void> _send(Map<String, dynamic> receipt) async {
    final c = receipt['fiscal'] as Map<String, dynamic>, r = await sendCoupon(c['id'] as String);
    c.addAll({'status': r.s('status'), 'offline': r.b('offline'), 'error': r.sn('error')});
    if (r.s('status') == 'failed') c['printed'] = false;
    if (!mounted) return;
    if (last?.sn('soldAt') == receipt['soldAt']) local.setJson(session.own('lastReceipt'), receipt);
    setState(() {});
    if (r.s('status') == 'failed') toast('ATK-ja nuk e pranoi kuponin: ${r.sn('error') ?? 'pa arsye'}', bad: true);
  }

  Future<void> _print(J r, {bool drawer = false, bool first = false}) async {
    try {
      if (!r.has('fiscal')) return await printer.receipt(r, session.business, store, drawer: drawer);
      final c = r.j('fiscal');
      // U krye pa letër dhe përgjigjja ende nuk ka ardhur, ose kuponi u refuzua dhe provohet përsëri.
      if (!first && c.s('status') == 'pending' && !c.b('offline')) await _send(r.m);
      await printCoupon(r, c, drawer: drawer, first: first);
      if (last?.sn('soldAt') == r.s('soldAt')) local.setJson(session.own('lastReceipt'), r.m);
      if (mounted) setState(() {});
    } catch (e) {
      fail(e);
      if (mounted) setState(() {}); // «kuponi nuk doli nga printeri»
    }
  }

  /// Kjo shitje lëshon kupon fiskal. Me para në dorë ai jepet gjithmonë në letër (UA 01/2026, neni 39).
  bool get _coupon => total > 0 && fiscalState(reg!) == FiscalState.ready;

  Future<void> cash() async {
    if (await _checked() && mounted) _cash();
  }

  /// Pas pagesës dritarja mbyllet; [print] thotë nëse del edhe fatura.
  Future<void> _done(BuildContext m, List<Map<String, dynamic>> payments, bool print, {double? tendered, J? customer}) async {
    await finish(payments, tendered: tendered, customer: customer, print: print);
    if (m.mounted) Navigator.pop(m);
  }

  void _cash() => modal<void>(context, 'Për pagesë: ${money(euro(total))}', (m) => _Cash(euro(total), _coupon, (t, print) => _done(m, total > 0 ? [{'method': 'cash', 'amount': euro(total)}] : [], print, tendered: t)));

  Future<void> card() async {
    if (total == 0 || !await _checked() || !mounted) return;
    Future<void> pay(BuildContext m, bool print) => _done(m, [{'method': 'card', 'amount': euro(total)}], print);
    await modal<void>(context, 'Pagesë me kartelë: ${money(euro(total))}', (m) => FormBox(
        no: 'Pagesa nuk u bë', submit: _enter('U pagua + ${_coupon ? 'kuponi' : 'fatura'}'), onSave: () => pay(m, true), other: (_coupon ? 'U pagua, kuponi në ekran' : 'U pagua', () => pay(m, false)),
        children: [
          const EnterKey(child: Text('Kryeni pagesën në terminalin e bankës. Çka tregoi ai?')),
          if (_coupon) const Muted('Kuponi në ekran vetëm kur klienti pajtohet ta marrë pa letër.', small: false),
        ]));
  }

  Future<void> credit() async {
    if (total == 0 || !await _checked() || !mounted) return;
    await modal<void>(context, 'Me borxh: ${money(euro(total))}', (m) => _Credit(total, _coupon, J(cat!).l('customers'), (c, print) => _done(m, [{'method': 'credit', 'amount': euro(total)}], print, customer: c)));
  }

  /* ── Bizneset ── */
  /// Blerësi i ri ose i plotësuar shihet menjëherë te lista e arkës.
  void _keepBuyer(J b) {
    final l = J(cat!).l('customers'), old = l.where((c) => c.s('id') == b.s('id')).firstOrNull;
    if (old != null && ['name', 'taxNumber', 'address'].every((k) => old.s(k) == b.s(k))) return;
    _patch({...cat!, 'customers': [for (final c in l) if (c.s('id') != b.s('id')) c.m, {...?old?.m, ...b.m}..remove('proforma')]});
  }

  Future<void> invoice() async {
    if (lines.isNotEmpty && (total == 0 || !await _checked() || !mounted)) return;
    final form = J.of(local.json(session.own('deal')) ?? const {}), l = J(cat!).l('customers');
    await modal<void>(context, total == 0 ? 'Faturë për biznes' : 'Faturë për biznes: ${money(euro(total))}', (m) => InvoiceBox(
          total: total, customers: l, start: l.where((c) => c.s('id') == form.s('buyer')).firstOrNull, paperReady: printer.hasA4, onBuyer: _keepBuyer,
          onCart: (b, items, p) {
            Navigator.pop(m);
            unawaited(_fill(b, items, p));
          },
          onTaken: (b, g) async {
            final r = J.of(await api.call('/sales/${g.s('id')}/taken', body: {}, key: newId()));
            toast('Malli u shënua i marrë. Fletëdërgesa ${r.s('deliveryNo')}.');
            unawaited(printDelivery(J({...g.m, 'deliveryNo': r.s('deliveryNo')}), b).catchError(fail));
          },
          onDone: (d, print) async {
            if (d.doc == 'proforma') return _proforma(m, d, print);
            await finish([{'method': d.pay, 'amount': euro(total)}], tendered: d.given, customer: d.buyer, print: print, deal: d);
            if (m.mounted) Navigator.pop(m);
          },
        ));
  }

  Future<void> _proforma(BuildContext m, Deal d, bool print) async {
    final old = lines, id = newId();
    final r = await session.act('Profaturë për ${d.buyer.s('name')}', '/proformas', {
      'id': id, 'storeId': storeId, 'customerId': d.buyer.s('id'), 'validUntil': d.until, 'items': [for (final l in old) {'productId': l.id, 'qty': l.qty, 'unitPrice': l.price, 'discount': euro(l.disc)}],
    }, key: id);
    if (m.mounted) Navigator.pop(m);
    setLines([]);
    toast(r == null ? 'Profatura u ruajt. Numri vjen kur të kthehet interneti.' : 'Profatura ${r['number']} u ruajt.', action: 'Kthe mallin në shportë', run: () => setLines([...old, ...lines]));
    if (r == null || !mounted) return;
    if (print) return printer.printDoc(J.of(await api.call('/proformas/$id')).j('doc'), session.businessId).catchError(fail);
    await showDoc(context, '/proformas/$id');
  }

  /// Malli i një blerjeje të mëparshme ose i një profature hyn në shportë. Çka mungon thuhet me emër.
  Future<void> _fill(J buyer, List<J> items, J? form) async {
    if (lines.isNotEmpty && !await sure(context, ['Në shportë ka ${lines.length} ${lines.length == 1 ? 'produkt' : 'produkte'}. Ato largohen dhe hyn ky mall.'], submit: 'Po, ndërroje')) return;
    if (!mounted) return;
    final by = {for (final p in products) p.s('id'): p}, gone = [for (final i in items) if (by[i.s('productId')] == null) i.s('name')], here = [for (final i in items) if (by[i.s('productId')] != null) i];
    var keep = false;
    final other = form == null ? const <J>[] : [for (final i in here) if (cents(i.n('unitPrice')) != cents(by[i.s('productId')]!.n('salePrice'))) i];
    if (other.isNotEmpty) {
      final text = other.take(5).map((i) => '«${i.s('name')}»: profatura ${money(i.n('unitPrice'))}, sot ${money(by[i.s('productId')]!.n('salePrice'))}').join('\n');
      if (session.can('pos.discount')) {
        final a = await modal<bool>(context, 'Çmimi ka ndryshuar', (m) => Gap([
              Text(text), const Text('Me cilin çmim shitet?'),
              Wrap(alignment: WrapAlignment.end, spacing: 9, runSpacing: 9, children: [Btn('Çmimi i sotëm', () => Navigator.pop(m, false)), Btn('Çmimi i profaturës', () => Navigator.pop(m, true), kind: K.primary)]),
            ]));
        if (a == null || !mounted) return;
        keep = a;
      } else if (!await sure(context, [text, 'Nuk keni të drejtë të mbani çmimin e vjetër: malli hyn me çmimin e sotëm.'], submit: 'Vazhdo me çmimin e sotëm') || !mounted) {
        return;
      }
    }
    setLines([
      for (final i in here)
        if (by[i.s('productId')]! case final p)
          Line(id: p.s('id'), name: p.s('name'), unit: p.s('unit'), vat: p.n('vatRate'), qty: i.n('qty'), price: keep ? i.n('unitPrice') : p.n('salePrice'), fixed: keep,
              pct: form == null || i.n('discount') == 0 ? 0 : i.n('discount') * 10000 / lineGross(i.n('unitPrice'), i.n('qty'))),
    ]);
    if (here.isNotEmpty) local.setJson(session.own('deal'), {'buyer': buyer.s('id'), if (form != null) 'proforma': form.s('id')});
    if (isPhoneOs) setState(() => sheet = true);
    if (gone.isNotEmpty) toast('Nuk ekzistojnë më dhe nuk hynë: ${gone.join(', ')}.', bad: true);
  }

  Future<double?> _qty(String name, String unit, double price, double? start) => modal<double>(context, name, (m) => _Qty(unit, price, start, (q) => Navigator.pop(m, q)));

  Future<void> editQty(Line l) async {
    final q = await _qty(l.name, l.unit, l.price, l.qty);
    if (q != null) setLines([for (final x in lines) identical(x, l) ? l.copy(qty: q) : x]);
  }

  void changeQty(Line l, double by) => setLines([for (final x in lines) if (!identical(x, l)) x else if (l.qty + by > 0) l.copy(qty: round3(l.qty + by))]);
  void remove(Line l) => setLines([for (final x in lines) if (!identical(x, l)) x]);

  Future<void> close() async {
    final r = reg!;
    final closed = await closeShift(context, r.s('shiftId'), before: () async {
      await offline.sync(session.businessId, retryFailed: true);
      // Shitja e refuzuar duhet të zgjidhet para numërimit, përndryshe do të dukej si diferencë në arkë.
      if (offline.of(session.businessId).any((i) => i.till && i.error != null)) throw const Fail('Ka shitje që serveri nuk i pranoi. Shihni «Veprime të padërguara» te Cilësimet.');
    });
    if (!closed || !mounted) return;
    if (J.of(cat).l('registers').any((x) => x.s('id') == r.s('id') && x.has('shiftId')) && offline.waiting(session.businessId)) {
      _patch(offline.overlay(cat!, session.businessId));
      session.tillChanged(r, storeId, store.s('name'), open: false);
    }
    await load();
  }

  FiscalState fiscalState(J r) => fiscal.state(session.business, r.s('id'), reg: r);

  /// Me kuponin fiskal të ndezur, pajisja e paregjistruar nuk shet. Në provë vetëm paralajmërohet.
  bool _blocked(J r) => fiscalState(r) == FiscalState.missing && session.business.s('fiscalMode') == 'live';

  Widget _fiscalNotes(J r) => ListenableBuilder(listenable: Listenable.merge([fiscalNet, api.online, offline]), builder: (context, _) {
        final state = fiscalState(r), n = fiscalNet.value, wait = n.waiting + couponsHere(), train = session.business.s('fiscalMode') == 'train';
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (state == FiscalState.missing) Note(_blocked(r) ? 'Kjo pajisje nuk është regjistruar për kupon fiskal, prandaj nuk mund të shesë. Regjistrojeni te Cilësimet.' : 'Kjo pajisje nuk është regjistruar për kupon fiskal: shitjet dalin pa të. Regjistrojeni te Cilësimet.', bad: true),
          if (train) const Note('USHTRIM. Kuponët nuk vlejnë dhe nuk shkojnë te ATK-ja. Stoku dhe paratë ndryshojnë si zakonisht.'),
          if (!train && state == FiscalState.ready && (!api.online.value || n.down || wait > 0)) Note('OFFLINE. Kuponët ruhen dhe dërgohen vetë te ATK-ja.${wait > 0 ? ' Presin $wait.' : ''}'),
          if (!train && state == FiscalState.ready && n.refused > 0) Note('ATK-ja nuk pranoi ${n.refused == 1 ? 'një kupon' : '${n.refused} kuponë'}.${session.can('sales.void') ? '' : ' Tregojani pronarit.'}', bad: true, trailing: session.can('sales.void') ? Btn('Shiko', () => refusedCoupons(context).then((_) => lookCoupons(storeId)), small: true) : null),
        ]);
      });

  Future<void> openShift(double amount) async {
    final id = reg!.s('id');
    final body = {'id': newId(), 'registerId': id, 'openingFloat': amount, 'openedAt': api.now.toUtc().toIso8601String()};
    try {
      // Mbyllja e mëparshme mund të jetë ende në radhë: hapja shkon pas saj.
      await offline.settle(session.businessId);
      if (offline.waiting(session.businessId)) throw const NetworkError();
      await api.call('/shifts/open', body: body);
      await load();
    } on NetworkError {
      offline.addShift(businessId: session.businessId, userId: session.uid, userName: session.me.s('name'), payload: body);
      _patch(offline.overlay({...cat!, 'registers': [for (final r in J(cat!).l('registers')) r.s('id') == id ? {...r.m, 'shiftId': null} : r.m]}, session.businessId));
      session.tillChanged(reg!, storeId, store.s('name'), open: true);
      toast('Arka u hap pa internet.');
    } on ApiError catch (e) {
      if (e.status == 409) await load();
      rethrow;
    }
  }

  /* ── Pamja ── */
  Widget _box(List<Widget> c) => Center(child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440), child: Panel(child: Gap(c)))));

  @override
  Widget build(BuildContext context) {
    if (session.stores.length > 1 && session.storeId.isEmpty) {
      return _box([const Head2('Në cilën pikë po punoni?'), for (final s in session.stores) Btn(s.s('name'), () => session.setStore(s.s('id')))]);
    }
    if (cat == null) return error == null ? const Center(child: CircularProgressIndicator()) : Padding(padding: const EdgeInsets.all(16), child: Align(alignment: Alignment.topCenter, child: Note(error is NetworkError ? 'Produktet e kësaj pike nuk janë shkarkuar ende. Shkarkohen vetë sapo të ketë internet, pastaj arka hapet edhe pa të.' : '$error', bad: true, trailing: Btn('Provo përsëri', load, small: true))));
    final r = reg, rs = J(cat!).l('registers');
    if (r == null) {
      return _box([
        const Head2('Zgjidhni arkën e kësaj pajisjeje'),
        for (final x in rs)
          Btn('${x.s('name')}${x.has('shiftId') ? ' (e hapur nga ${x.s('openedBy')})' : ''}', () {
            local.set('register:$storeId', x.s('id'));
            setState(() {});
          }),
        if (rs.isEmpty) const Text('Kjo pikë nuk ka arkë. Shtojeni te Cilësimet.'),
      ]);
    }
    if (r.sn('shiftId') == null) return _box([Head2('Hap «${r.s('name')}»'), _Open(openShift)]);
    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth >= 760) return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: _left()), SizedBox(width: c.maxWidth > 1600 ? 460 : c.maxWidth > 1250 ? 440 : c.maxWidth > 1050 ? 400 : 340, child: _cart(r, false))]);
      return Stack(children: [
        Column(children: [
          if (!sheet) _fiscalNotes(r),
          Expanded(child: _left()),
          Material(
            color: Pal.tag,
            child: InkWell(
              onTap: () {
                FocusScope.of(context).unfocus();
                clearToasts(); // Njoftimi i shitjes së fundit do të mbulonte butonat e pagesës.
                setState(() => sheet = true);
              },
              child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13), child: Row(children: [
                if (paid != null && lines.isEmpty) ...[Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(paid!.change > 0 ? 'Kusuri' : 'U pagua', style: const TextStyle(color: Pal.tagInk, fontSize: 18, fontWeight: FontWeight.w700)), const Text('Shporta (0)', style: TextStyle(color: Pal.tagInk, fontSize: 13))])), Amount(money(paid!.change > 0 ? paid!.change : paid!.total), bold: true, size: 34, color: Pal.tagInk)]
                else ...[Expanded(child: Text('Shporta (${lines.length})', style: const TextStyle(color: Pal.tagInk, fontSize: 16))), Amount(money(euro(total)), bold: true, size: 26, color: Pal.tagInk)],
              ])),
            ),
          ),
        ]),
        if (sheet) Positioned.fill(child: PopScope(canPop: false, child: _cart(r, true))),
      ]);
    });
  }

  List<J> get shown {
    final s = parseScan(search.text).code.toLowerCase();
    if (s.isNotEmpty) return products.where((p) => p.s('name').toLowerCase().contains(s) || p.ss('barcodes').any((b) => b.startsWith(s))).take(80).toList();
    if (chip == 'quick') {
      final q = products.where((p) => p.b('quick')).toList();
      return q.isEmpty ? products.take(80).toList() : q;
    }
    return chip == 'all' ? products : products.where((p) => p.s('categoryId') == chip).toList();
  }

  Widget _left() {
    final p = context.p, list = shown;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
      child: Column(children: [
        Row(children: [
          Expanded(
              child: TextField(
                  key: const ValueKey('f:Skano ose kërko produkt'), controller: search, focusNode: focus, autofocus: !isPhoneOs, autocorrect: false, enableSuggestions: false, textInputAction: keepFocus,
                  onChanged: (_) => setState(() {}), onSubmitted: (_) => submit(), style: const TextStyle(fontSize: 16),
                  decoration: InputDecoration(hintText: 'Skano ose kërko (3*kod për tri copë)', prefixIcon: const Icon(LucideIcons.search, size: 18), suffixIcon: search.text.isEmpty ? null : IconButton(tooltip: 'Pastro', icon: const Icon(LucideIcons.x, size: 17), onPressed: () => setState(search.clear))))),
          if (isPhoneOs) ...[const SizedBox(width: 8), IcoBtn(LucideIcons.camera, 'Skano me kamerë', camera, boxed: true)],
        ]),
        const SizedBox(height: 10),
        Align(alignment: Alignment.centerLeft, child: Chips(search.text.isEmpty ? chip : null, [('quick', 'Të shpejta'), ('all', 'Të gjitha'), for (final x in J(cat!).l('categories')) (x.s('id'), x.s('name'))], (k) => setState(() {
              chip = k;
              search.clear();
            }))),
        const SizedBox(height: 10),
        Expanded(
          child: list.isEmpty
              ? const Empty('Asnjë produkt.')
              : GridView.builder(
                  padding: const EdgeInsets.only(bottom: 14), itemCount: list.length,
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 190, mainAxisExtent: 102, mainAxisSpacing: 9, crossAxisSpacing: 9),
                  itemBuilder: (_, i) {
                    final x = list[i];
                    return Material(
                      color: p.surface, clipBehavior: Clip.antiAlias, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: p.line)),
                      child: InkWell(
                        onTap: () {
                          final q = parseScan(search.text).qty;
                          setState(search.clear);
                          pick(x, q > 0 ? q : 1);
                        },
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Expanded(child: Padding(padding: const EdgeInsets.fromLTRB(11, 9, 11, 2), child: Text(x.s('name'), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w500)))),
                          Container(color: Pal.tag, padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5), child: Row(children: [Expanded(child: Amount(money(x.n('salePrice')), bold: true, color: Pal.tagInk)), Text('/${x.s('unit')}', style: const TextStyle(color: Pal.tagInk, fontSize: 12))])),
                        ]),
                      ),
                    );
                  }),
        ),
      ]),
    );
  }

  void camera() {
    String? missing;
    modal<void>(context, 'Skano barkodin', (m) => Gap([
          Scanner((c) {
            final ok = enter(c, camera: true);
            missing = ok ? null : c;
            cart.value++;
            scanned(ok);
          }),
          // Shporta shihet këtu: kamera e mbulon arkën dhe arkëtari duhet ta dijë çfarë u shtua.
          ValueListenableBuilder(valueListenable: cart, builder: (_, _, _) => Gap(by: 10, [
                if (missing != null) Note('«$missing» nuk është në katalog.${session.can('products.manage') ? ' Shtojeni te Produktet.' : ''}', bad: true),
                if (lines.isEmpty) const Muted('Drejtojeni kamerën te barkodi. Kamera mbetet e hapur për disa artikuj radhazi.')
                else ...[
                  for (final l in lines.reversed.take(4)) _line(l, missing == null && identical(l, lines.last)),
                  if (lines.length > 4) Muted('dhe ${lines.length - 4} të tjera në shportë'),
                  const Muted('Për një copë tjetër të njëjtë shtypni +, ose largojeni kodin nga kamera dhe skanojeni përsëri.'),
                  Btn('Vazhdo te shporta, ${money(euro(total))}', () {
                    Navigator.pop(m);
                    setState(() => sheet = true);
                  }, kind: K.primary),
                ],
              ])),
        ]));
  }

  Widget _cart(J r, bool phone) {
    final p = context.p, any = lines.isNotEmpty, done = any ? null : paid;
    return LayoutBuilder(builder: (context, box) => Container(
      decoration: BoxDecoration(color: p.surface, border: Border(left: BorderSide(color: p.line))),
      child: Material(
        type: MaterialType.transparency,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 7, 6, 7), decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
            child: Row(children: [
              Expanded(child: Text(r.s('name'), overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium)),
              if (held.isNotEmpty) Btn('Në pritje (${held.length})', showHeld, small: true),
              IcoBtn(LucideIcons.pause, 'Lëre në pritje', any ? () {
                setHeld([...held.map((h) => h.m), {'at': DateTime.now().toIso8601String(), 'lines': [for (final l in lines) l.json()]}]);
                setLines([]);
              } : null),
              if (session.can('pos.discount')) IcoBtn(LucideIcons.percent, 'Zbritje', any ? discountDialog : null),
              IcoBtn(LucideIcons.trash2, 'Zbraz shportën', any ? () {
                final old = lines;
                setLines([]);
                toast('Shporta u zbraz.', action: 'Ktheje', run: () => setLines([...old, ...lines]));
              } : null),
              if (phone) IcoBtn(LucideIcons.x, 'Mbyll shportën', () => setState(() => sheet = false)),
            ]),
          ),
          _fiscalNotes(r),
          Expanded(
            child: done != null
                ? _paid(done)
                : !any
                ? Center(child: SingleChildScrollView(padding: const EdgeInsets.all(20), child: Column(children: [
                    Muted('Skanoni produktin e parë.', small: false), const SizedBox(height: 18),
                    if (last != null) Btn(last!.has('fiscal') ? 'Printo kuponin e fundit' : last!.s('doc') == 'monthly' ? 'Printo fletëdërgesën e fundit' : 'Printo faturën e fundit', () => last!.has('doc') ? _paper(last!) : _print(last!), icon: LucideIcons.printer, small: true),
                    const SizedBox(height: 9),
                    Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [Btn('Hyrje / dalje parash', moveCash, small: true), Btn('Mbyll arkën', close, small: true)]),
                  ])))
                : ListView.builder(itemCount: lines.length, itemBuilder: (_, i) => _line(lines[lines.length - 1 - i], i == 0)),
          ),
          if (discount > 0) Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 8), child: Row(children: [const Expanded(child: Text('Zbritja')), Amount('-${money(euro(discount))}', color: p.bad)])),
          () {
            final size = sumSize(box.maxWidth, MediaQuery.sizeOf(context).height, phone: phone, pick: local.get('sumSize'));
            return done != null && done.change > 0 ? SumBar('Kusuri', money(done.change), size, valueKey: const ValueKey('change')) : SumBar(done == null ? 'Totali' : 'U pagua', money(done?.total ?? euro(total)), size, valueKey: const ValueKey('total'));
          }(),
          Padding(
            padding: const EdgeInsets.all(13),
            child: Gap(by: 8, [
              Row(children: [
                Expanded(child: SizedBox(height: 54, child: Btn('Cash', any && !_blocked(r) ? cash : null, icon: LucideIcons.banknote, kind: K.primary))), const SizedBox(width: 8),
                Expanded(child: SizedBox(height: 54, child: Btn('Kartelë', any && total > 0 && !_blocked(r) ? card : null, icon: LucideIcons.creditCard))),
              ]),
              Row(children: [
                if (session.can('pos.credit')) ...[Expanded(child: Btn('Me borxh', any && total > 0 && !_blocked(r) ? credit : null)), const SizedBox(width: 8)],
                Expanded(child: Btn('Faturë për biznes', any && total == 0 ? null : invoice)),
              ]),
            ]),
          ),
        ]),
      ),
    ));
  }

  Widget _paid(Paid d) {
    Widget row(String label, String value) => Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Row(children: [Text(label, style: const TextStyle(fontSize: 19)), const SizedBox(width: 12), Expanded(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: Amount(value, bold: true, size: 26)))]));
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
      child: Gap(by: 6, [
        Row(children: [Icon(LucideIcons.circleCheck, size: 21, color: context.p.good), const SizedBox(width: 8), Text(d.how == 'credit' ? 'U shënua borxh' : d.how == 'card' ? 'U pagua me kartelë' : 'U pagua', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: context.p.good))]),
        if (d.change > 0) ...[row('Totali', money(d.total)), if (d.given case final g?) row('Klienti dha', money(g))],
        if (d.receipt['fiscal'] != null) ...[
          _couponState(J.of(d.receipt['fiscal'])),
          if (d.receipt['paper'] == true && J.of(d.receipt['fiscal']).s('status') != 'failed' && !couponPrinted(J.of(d.receipt['fiscal']))) const Note('Kuponi nuk doli nga printeri. Klienti duhet ta marrë në letër.', bad: true),
        ],
        if (d.receipt['doc'] != null)
          Align(alignment: Alignment.centerLeft, child: d.receipt['invoice'] != null ? Pill('Fatura ${d.receipt['invoice']}', Tone.good) : d.receipt['deliveryNo'] != null ? Pill('Fletëdërgesa ${d.receipt['deliveryNo']}', Tone.good) : const Pill('Numri vjen kur të kthehet interneti', Tone.warn)),
        const Muted('Largohet kur të skanohet produkti tjetër.'),
        const SizedBox(height: 4),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (d.receipt['doc'] != null) ...[
            if (d.receipt['invoiceId'] != null || d.receipt['deliveryNo'] != null) Btn(d.receipt['deliveryNo'] != null ? 'Printo fletëdërgesën' : 'Printo A4', () => _paper(J(d.receipt)), icon: LucideIcons.printer, small: true),
            if (d.receipt['invoiceId'] != null) Btn('Shiko faturën', () => showDoc(context, '/invoices/${d.receipt['invoiceId']}'), small: true),
          ] else if (d.receipt['fiscal'] == null) Btn('Printo faturën', () => _print(J(d.receipt)), icon: LucideIcons.printer, small: true)
          else if (J.of(d.receipt['fiscal']) case final c) ...[
            if (c.s('status') == 'failed') Btn('Provo përsëri', () => _retry(d.receipt), small: true)
            else ...[
              Btn('Shfaq kuponin me QR', () => showCoupon(context, J(d.receipt), c), icon: LucideIcons.qrCode, small: true),
              Btn(couponPrinted(c) ? 'Printo kopje' : 'Printo kuponin', () => _print(J(d.receipt)), icon: LucideIcons.printer, small: true),
            ],
          ], Btn('Hyrje / dalje parash', moveCash, small: true), Btn('Mbyll arkën', close, small: true),
        ]),
      ]),
    );
  }

  Widget _couponState(J c) => switch (c.s('status')) {
        'sent' when c.s('mode') == 'train' => const Align(alignment: Alignment.centerLeft, child: Pill('Kupon ushtrimi, nuk shkoi te ATK-ja')),
        'sent' => const Align(alignment: Alignment.centerLeft, child: Pill('Kuponi u pranua nga ATK-ja', Tone.good)),
        'failed' => Note('ATK-ja nuk e pranoi kuponin: ${c.sn('error') ?? 'pa arsye'}', bad: true),
        _ => c.b('offline') ? const Align(alignment: Alignment.centerLeft, child: Pill('Kuponi: OFFLINE, dërgohet vetë', Tone.warn)) : const Align(alignment: Alignment.centerLeft, child: Pill('Kuponi po dërgohet te ATK-ja')),
      };

  /// I njëjti kupon provohet edhe një herë; kur pranohet, printohet.
  Future<void> _retry(Map<String, dynamic> receipt) async {
    try {
      await api.call('/fiscal/coupons/${(receipt['fiscal'] as Map)['id']}/retry', method: 'POST');
      await _send(receipt);
      if ((receipt['fiscal'] as Map)['status'] != 'failed') await _print(J(receipt));
    } catch (e) {
      fail(e);
    }
  }

  /// Stoku i mbetur, kur shporta e kalon atë dhe biznesi do paralajmërim.
  double? _missing(Line l) {
    if (session.business.s('stockPolicy') == 'allow') return null;
    final have = products.where((p) => p.s('id') == l.id).firstOrNull?.nn('qty');
    return have != null && lines.where((x) => x.id == l.id).fold(0.0, (a, x) => a + x.qty) > have ? have : null;
  }

  Widget _line(Line l, bool newest) {
    final p = context.p, weight = byWeight(l.unit), minus = !weight && l.qty > 1;
    Widget step(IconData i, String label, void Function() f) => InkWell(onTap: f, child: SizedBox(width: 38, height: 38, child: Icon(i, size: 17, semanticLabel: '$label: ${l.name}')));
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
      decoration: BoxDecoration(color: newest ? p.warnBg.withValues(alpha: .7) : null, border: Border(bottom: BorderSide(color: p.line))),
      child: Column(children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: Text(l.name, style: const TextStyle(fontWeight: FontWeight.w600))), const SizedBox(width: 8), Amount(money(euro(l.net)), bold: true)]),
        const SizedBox(height: 4),
        Row(children: [
          Expanded(child: Text.rich(TextSpan(text: '${money(l.price)}/${l.unit}', children: [
            if (_missing(l) case final h?) TextSpan(text: h > 0 ? '  në stok ${qty(h)}' : '  pa stok', style: TextStyle(color: p.bad, fontWeight: FontWeight.w600)),if (l.pct > 0) TextSpan(text: '  -${qty(l.pct)}%', style: TextStyle(color: p.bad))]), style: TextStyle(color: p.muted, fontSize: 13))),
          Material(
            color: p.surface, clipBehavior: Clip.antiAlias, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9), side: BorderSide(color: p.line)),
            child: Row(children: [
              step(minus ? LucideIcons.minus : LucideIcons.trash2, minus ? 'Zvogëlo' : 'Hiq', () => minus ? changeQty(l, -1) : remove(l)),
              InkWell(onTap: () => editQty(l), child: Semantics(button: true, label: 'Ndrysho sasinë: ${l.name}', child: Container(constraints: const BoxConstraints(minWidth: 44), height: 38, alignment: Alignment.center, padding: const EdgeInsets.symmetric(horizontal: 4), child: Amount(qty(l.qty))))),
              step(LucideIcons.plus, 'Shto', () => weight ? editQty(l) : changeQty(l, 1)),
            ]),
          ),
        ]),
      ]),
    );
  }

  void showHeld() => modal<void>(context, 'Shporta në pritje', (m) => Gap([
        for (final h in held)
          Row(children: [
            Expanded(child: Text('${fmtClock(h.s('at'))} · ${h.l('lines').length} artikuj · ${money(euro(h.l('lines').fold(0, (a, l) => a + Line.of(l).net)))}')),
            Btn('Vazhdo', () {
              final now = lines;
              setHeld([for (final x in held) if (x.s('at') != h.s('at')) x.m, if (now.isNotEmpty) {'at': DateTime.now().toIso8601String(), 'lines': [for (final l in now) l.json()]}]);
              setLines([for (final l in h.l('lines')) Line.of(l)]);
              _reprice();
              Navigator.pop(m);
            }, kind: K.primary, small: true),
          ]),
      ]));

  void discountDialog() {
    final c = TextEditingController(), gross = euro(total + discount);
    void apply(BuildContext m, double v) {
      setLines([for (final l in lines) l.copy(pct: v)]);
      Navigator.pop(m);
    }

    modal<void>(context, 'Zbritje për gjithë shportën', (m) => StatefulBuilder(builder: (_, set) => FormBox(submit: 'Zbato', onSave: () async {
          final n = parseNum(c.text);
          if (n == null) throw const Fail('Përqindja duhet të jetë 0–100.');
          apply(m, n);
        }, children: [
          Txt('Përqindja', c, number: true, most: 100, big: true, auto: true, placeholder: '0', onChanged: (_) => set(() {})),
          Row(children: [for (final x in [0, 5, 10, 20]) Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 3), child: Btn('$x%', () => apply(m, x.toDouble()))))]),
          Muted('Rreth ${money((parseNum(c.text) ?? 0) * gross / 100)} zbritje'),
        ])));
  }

  void moveCash() {
    final sum = TextEditingController(), note = TextEditingController(), id = newId();
    var type = 'out';
    modal<void>(context, 'Hyrje ose dalje parash', (m) => FormBox(onSave: () async {
          final n = parseNum(sum.text) ?? 0;
          if (n <= 0) throw const Fail('Shkruani shumën.');
          if (!await sure(m, [if (n >= 1000) '${type == 'in' ? 'Po hyjnë' : 'Po dalin'} ${money(n)}. A është shuma e saktë?'])) return;
          final r = await session.act(type == 'in' ? 'Hyrje parash' : 'Dalje parash', '/shifts/${reg!.s('shiftId')}/cash', {'type': type, 'amount': parseNum(sum.text), 'note': note.text.trim()}, kind: 'cash', key: id, total: parseNum(sum.text));
          toast(said(r, 'U regjistrua.'));
          if (m.mounted) Navigator.pop(m);
        }, children: [
          Half(Sel('Lloji', type, const [('out', 'Dalje (tërheqje)'), ('in', 'Hyrje (depozitë)')], (v) => type = v)),
          Half(Txt('Shuma', sum, number: true, required: true, auto: true, placeholder: '0,00')),
          Txt('Arsyeja', note, required: true, placeholder: 'p.sh. iu dorëzuan pronarit'),
        ]));
  }
}

class _Open extends StatefulWidget {
  const _Open(this.onOpen);
  final Future<void> Function(double) onOpen;
  @override
  State<_Open> createState() => _OpenState();
}

class _OpenState extends State<_Open> {
  final c = TextEditingController();
  @override
  Widget build(BuildContext context) => FormBox(cancel: false, submit: 'Hap arkën', onSave: () async {
        final n = parseNum(c.text.isEmpty ? '0' : c.text);
        if (n == null || n < 0) throw const Fail('Shuma nuk është e vlefshme.');
        if (!await sure(context, [if (n >= 1000) 'Arka po hapet me ${money(n)} në sirtar. A është shuma e saktë?'])) return;
        await widget.onOpen(n);
      }, children: [Txt('Paratë në sirtar në fillim', c, number: true, most: 20000, big: true, auto: true, placeholder: '0,00', hint: 'Kusuri me të cilin e filloni ditën')]);
}

class _Total extends StatelessWidget {
  const _Total(this.label, this.value, {this.bad = false});
  final String label, value;
  final bool bad;
  @override
  Widget build(BuildContext context) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11), decoration: BoxDecoration(color: context.p.sunk, borderRadius: BorderRadius.circular(10)),
      child: Row(children: [Expanded(child: Text(label)), Amount(value, bold: true, size: 24, color: bad ? context.p.bad : null)]));
}

class _Qty extends StatefulWidget {
  const _Qty(this.unit, this.price, this.start, this.onOk);
  final String unit;
  final double price;
  final double? start;
  final void Function(double) onOk;
  @override
  State<_Qty> createState() => _QtyState();
}

class _QtyState extends State<_Qty> {
  late final c = TextEditingController(text: numText(widget.start));
  @override
  Widget build(BuildContext context) {
    final n = parseNum(c.text);
    return FormBox(submit: widget.start == null ? 'Shto në shportë' : 'Ndrysho', onSave: () async {
      final v = round3(parseNum(c.text) ?? 0);
      if (v <= 0) throw const Fail('Shkruani sasinë.');
      widget.onOk(v);
    }, children: [
      Txt('Sasia (${widget.unit})', c, number: true, most: 9999, dec: byWeight(widget.unit) ? 3 : 0, weight: byWeight(widget.unit), big: true, auto: true, placeholder: byWeight(widget.unit) ? '0,000' : '1', onChanged: (_) => setState(() {})),
      _Total('${money(widget.price)}/${widget.unit}', money(n == null ? 0 : euro(lineGross(widget.price, n)))),
    ]);
  }
}

/// Enter-i e mbyll shitjen dhe e printon faturën; pa faturë mbyllet vetëm me klikim, dhe me kupon fiskal nuk mbyllet pa letër.
String _enter(String s) => isPhoneOs ? s : '$s (Enter)';
String payEnter(bool coupon) => _enter('Përfundo + ${coupon ? 'kuponi' : 'fatura'}');
const payOnly = 'Përfundo';

class _Cash extends StatefulWidget {
  const _Cash(this.total, this.coupon, this.onPay);
  final double total;
  final bool coupon;
  final Future<void> Function(double?, bool print) onPay;
  @override
  State<_Cash> createState() => _CashState();
}

class _CashState extends State<_Cash> {
  final c = TextEditingController();
  @override
  Widget build(BuildContext context) {
    final t = parseNum(c.text), change = t == null ? 0 : cents(t) - cents(widget.total);
    final bills = {for (final b in [5, 10, 20, 50, 100]) (widget.total / b).ceil() * b}.where((b) => b > widget.total).take(4);
    Future<void> pay(bool print) async {
      final t = parseNum(c.text);
      if (t != null && cents(t) < cents(widget.total)) throw const Fail('Shuma e dhënë është më e vogël se totali.');
      if (t != null && t > widget.total + 500) throw const Fail('Shuma që dha klienti duket gabim. Mos skanuat një produkt në këtë fushë?');
      await widget.onPay(t, print);
    }

    return FormBox(submit: payEnter(widget.coupon), onSave: () => pay(true), other: widget.coupon ? null : (payOnly, () => pay(false)), children: [
      Txt('Klienti dha', c, number: true, big: true, auto: true, placeholder: money(widget.total), hint: 'Lëreni bosh nëse dha shumën e saktë', onChanged: (_) => setState(() {})),
      Row(children: [for (final b in bills) Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 3), child: Btn('$b €', () => setState(() => c.text = '$b'))))]),
      _Total('Kusuri', money(euro(change)), bad: change < 0),
    ]);
  }
}

class _Credit extends StatefulWidget {
  const _Credit(this.total, this.coupon, this.customers, this.onPay);
  final int total;
  final bool coupon;
  final List<J> customers;
  final Future<void> Function(J, bool print) onPay;
  @override
  State<_Credit> createState() => _CreditState();
}

class _CreditState extends State<_Credit> {
  J? who;
  String text = '';
  @override
  Widget build(BuildContext context) {
    final limit = who?.nn('creditLimit'), over = limit != null && cents(who!.n('balance')) + widget.total > cents(limit);
    final s = text.trim().toLowerCase();
    Future<void> pay(bool print) async {
      if (who == null) throw const Fail('Zgjidhni klientin që merr mallin me borxh.');
      await widget.onPay(who!, print);
    }

    return FormBox(submit: payEnter(widget.coupon), onSave: () => pay(true), other: widget.coupon ? null : (payOnly, () => pay(false)), children: [
      if (who != null)
        EnterKey(child: Row(children: [Expanded(child: two(who!.s('name'), 'Borxhi tani ${money(who!.n('balance'))}${limit == null ? '' : ', limiti ${money(limit)}'}')), Btn('Ndërro', () => setState(() => who = null), small: true)]))
      else
        Gap(by: 4, [
          SearchBox('Kërko klientin', (v) => setState(() => text = v)),
          for (final c in widget.customers.where((c) => s.isEmpty || c.s('name').toLowerCase().contains(s) || c.s('phone').contains(s)).take(6)) ListTile(dense: true, contentPadding: const EdgeInsets.symmetric(horizontal: 8), title: Text(c.s('name')), trailing: Muted(c.s('phone')), onTap: () => setState(() => who = c)),
          if (widget.customers.isEmpty) const Muted('Asnjë klient. Shtojini te «Klientët».'),
        ]),
      _Total('Shkon borxh', money(euro(widget.total))),
      if (over) const Note('Kjo shitje e kalon limitin e borxhit të klientit.', bad: true),
    ]);
  }
}

import 'dart:async';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/coupon.dart';
import '../core/dates.dart';
import '../core/fiscal.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/papers.dart';
import '../core/print.dart';
import '../core/session.dart';
import '../main.dart';
import '../theme.dart';
import '../ui.dart';
import 'business.dart';
import 'buyer.dart';
import 'fiscal.dart' show againCoupon, paperSale;
import 'paper.dart';
import 'pos.dart' show byWeight, newId;

Widget _status(J r) => r.s('status') == 'voided' ? const Pill('Anuluar', Tone.bad) : r.n('returned') > 0 ? Pill(r.n('returned') >= r.n('total') ? 'Kthyer' : 'Kthyer pjesërisht', Tone.warn) : const Pill('Në rregull', Tone.good);

class SalesPage extends StatefulWidget {
  const SalesPage({super.key});
  @override
  State<SalesPage> createState() => _SalesPageState();
}

class _SalesPageState extends State<SalesPage> with Queries, Wishes {
  @override
  String get wishPage => 'sales';
  @override
  void take(String what, J of) => what == 'one' ? open(of) : set(() => p = (from: of.s('from'), to: of.s('to')));

  Period p = (from: today(), to: today());
  String text = '', status = '', method = '', user = '', fromHour = '0', toHour = '24';
  int at = 0;
  late final q = query(), names = query();
  void set(void Function() f) => setState(() {
        f();
        at = 0;
      });

  @override
  Widget build(BuildContext context) {
    q.use('/sales${qs({'storeId': session.storeId, 'from': p.from, 'to': p.to, 'q': text.trim(), 'status': status, 'method': method, 'userId': user, 'fromHour': fromHour == '0' ? '' : fromHour, 'toHour': toHour == '24' ? '' : toHour, 'page': at})}');
    names.use(session.can('sales.view') ? '/staff/names' : null);
    final t = q.row?.j('totals'), rows = q.row?.l('rows') ?? const [];
    return PageBody(title: 'Historia e shitjeve', sub: t == null ? null : '${t.i('count')} shitje, ${money(t.n('total'))}', onRefresh: q.reload, actions: [
      if (session.can('sales.void') && (session.business.sn('fiscalMode') ?? 'off') != 'off') Btn('Kupon nga blloku i letrës', () => paperSale(context, q.reload)),
    ], children: [
      PeriodPicker(p, (v) => set(() => p = v)),
      Filters([
        SearchBox('Nr. i shitjes ose produkti', (v) => set(() => text = v)),
        Sel('Statusi', status, [const ('', 'Çdo status'), const ('completed', 'Të kryera'), const ('voided', 'Të anuluara'), const ('returned', 'Me kthime'), const ('invoiced', 'Me faturë tatimore'), if ((session.business.sn('fiscalMode') ?? 'off') != 'off') const ('uncouponed', 'Pa kupon fiskal')], (v) => set(() => status = v), bare: true),
        Sel('Pagesa', method, const [('', 'Çdo pagesë'), ('cash', 'Cash'), ('card', 'Kartelë'), ('credit', 'Borxh')], (v) => set(() => method = v), bare: true),
        Sel('Nga ora', fromHour, [('0', 'Nga çdo orë'), for (var h = 1; h < 24; h++) ('$h', 'Nga ora $h:00')], (v) => set(() {
              fromHour = v;
              if (int.parse(toHour) <= int.parse(v)) toHour = '24';
            }), bare: true),
        Sel('Deri në orën', toHour, [for (var h = int.parse(fromHour) + 1; h < 24; h++) ('$h', 'Deri në $h:00'), ('24', 'Deri në fund')], (v) => set(() => toHour = v), bare: true),
        if (names.data != null) Sel('Punëtori', user, [('', 'Çdo punëtor'), for (final n in names.list) (n.s('id'), n.s('name'))], (v) => set(() => user = v), bare: true),
      ]),
      if (offline.of(session.businessId).where((i) => i.kind == 'sale').toList() case final wait when wait.isNotEmpty)
        Note('${wait.length} shitje, gjithsej ${money(wait.fold(0.0, (a, i) => a! + (i.total ?? 0)))}, presin në këtë pajisje dhe shfaqen këtu pasi të dërgohen.'),
      Load(q, () => Gap([
            Panel(flush: true, child: Tbl<J>(rows, [
              Col('Nr.', (r) => r.has('doc') ? two('#${r.i('number')}', r.sn('invoice') ?? 'Pret faturën') : '#${r.i('number')}', w: 104), Col('Koha', (r) => fmtTime(r.sn('soldAt'))), Col('Punëtori', (r) => two(r.s('userName'), session.stores.length > 1 && session.storeId.isEmpty ? r.s('store') : null), hide: true),
              Col('Pagesa', (r) => two(r.s('methods').split(',').where((m) => m.isNotEmpty).map((m) => kMethods[m]).join(' + '), r.sn('customer')), hide: true),
              Col('Statusi', (r) => Wrap(spacing: 5, runSpacing: 4, children: [_status(r), if (r.b('offline')) const Pill('Offline')])), Col('Totali', (r) => money(r.n('total')), right: true),
            ], onRow: open, empty: 'Asnjë shitje për këto filtra.')),
            if (at > 0 || rows.length == 100) Wrap(spacing: 8, children: [Btn('Më të reja', at > 0 ? () => setState(() => at--) : null), Btn('Më të vjetra', rows.length == 100 ? () => setState(() => at++) : null)]),
          ])),
    ]);
  }

  void open(J r) => modal<void>(context, 'Shitja #${r.i('number')}', wide: true, (_) => Fetch('/sales/${r.s('id')}', (context, d) => Load(d, () => _detail(context, d))));

  Widget _detail(BuildContext context, Q d) {
    final s = d.row!, items = s.l('items'), returns = s.l('returns'), done = s.s('status') == 'completed', vid = newId(), kept = s.l('coupons'), tax = soldCoupon(s), papers = s.l('invoices');
    void changed() {
      d.reload();
      q.reload();
    }

    return Gap([
      Muted('${fmtTime(s.sn('soldAt'))}, ${s.s('userName')}, ${s.s('store')}, ${s.s('register')}${s.sn('customer') == null ? '' : ', klienti ${s.s('customer')}'}${s.b('offline') ? ', kryer pa internet' : ''}', small: false),
      if (s.s('status') == 'voided') Note('Anuluar nga ${s.s('voidedByName')} më ${fmtTime(s.sn('voidedAt'))}: ${s.s('voidReason')}', bad: true),
      Tbl<J>(items, [
        Col('Produkti', (i) => i.n('returnedQty') > 0 ? two(i.s('name'), 'Kthyer ${qty(i.n('returnedQty'))}') : i.s('name')), Col('Sasia', (i) => '${qty(i.n('qty'))} ${i.s('unit')}', right: true), Col('Çmimi', (i) => money(i.n('unitPrice')), right: true, hide: true),
        Col('Zbritja', (i) => i.n('discount') > 0 ? money(i.n('discount')) : '—', right: true, hide: true), Col('Totali', (i) => money(i.n('total')), right: true),
      ]),
      PL([if (s.n('discount') > 0) ('Zbritje gjithsej', money(s.n('discount')), 0), for (final p in s.l('payments')) (kMethods[p.s('method')]!, money(p.n('amount')), 0), ('Totali', money(s.n('total')), 2)]),
      if (s.has('doc') && done && papers.isEmpty) Note(s.s('doc') == 'monthly' ? 'Fletëdërgesa ${s.s('deliveryNo')}. Hyn te fatura e muajit.' : 'Kjo shitje pret faturën tatimore: kur u krye mungonin të dhënat ose interneti.'),
      for (final i in papers)
        Row(children: [
          Expanded(child: two(i.s('kind') == 'credit' ? 'Notë krediti ${i.s('number')}' : 'Fatura ${i.s('number')}', fmtTime(i.sn('issuedAt')))), Amount(money(i.n('total')), color: i.s('kind') == 'credit' ? context.p.bad : null), const SizedBox(width: 8),
          Btn('Shiko', () => showDoc(context, '/invoices/${i.s('id')}'), small: true),
        ]),
      for (final c in kept) if (c.s('status') == 'failed') Note('ATK-ja nuk e pranoi kuponin ${c.i('no')}: ${c.sn('error') ?? 'pa arsye'}', bad: true),
      if (s.sn('paperNo') case final n?) Muted('Nga kuponi nr. $n i bllokut të letrës'),
      for (final r in returns)
        Row(children: [Expanded(child: two('Kthim: ${r.s('reason')}', '${fmtTime(r.sn('createdAt'))}, ${r.s('userName')}, ${kMethods[r.s('method')]}${r.b('restock') ? '' : ', malli nuk u fut në stok'}')), Amount('-${money(r.n('total'))}', color: context.p.bad), if (kept.where((c) => c.s('returnId') == r.s('id') && c.s('status') != 'failed').firstOrNull case final c?) ...[const SizedBox(width: 6), IcoBtn(LucideIcons.printer, 'Printo kuponin e kthimit', () => printCoupon(s, c, back: _back(s, r)).catchError(fail))]]),
      Wrap(alignment: WrapAlignment.end, spacing: 9, runSpacing: 9, children: [
        if (done && session.can('sales.void') && !s.has('shiftClosedAt') && returns.isEmpty)
          Btn('Anulo shitjen', () => ask(context, 'Anulo shitjen #${s.i('number')}', text: 'Malli kthehet në stok dhe paratë dalin nga arka.', label: 'Arsyeja', submit: 'Anulo shitjen', onOk: (reason) async {
                final tax = _coupon(s, kCancel, items, s.l('payments'));
                final how = {'status': 'voided', 'voidedByName': session.me.s('name'), 'voidedByNo': session.me.m['staffNo'], 'voidReason': reason};
                final r = await session.act('Anulim i shitjes #${s.i('number')}', '/sales/${s.s('id')}/void', {'reason': reason, 'fiscal': tax}, key: vid, total: s.n('total'), queued: () {
                  _patchSale(s, {'status': 'voided', 'voidedByName': session.me.s('name'), 'voidedAt': DateTime.now().toUtc().toIso8601String(), 'voidReason': reason}, {'status': 'voided'});
                  session.patchStock(s.s('storeId'), {for (final i in items) i.s('productId'): i.n('qty')});
                });
                toast(said(r, 'Shitja u anulua.'));
                if (tax != null) unawaited(_issued(J({...s.m, ...how}), tax, r != null));
                changed();
              }), kind: K.danger),
        if (done && session.can('sales.refund') && items.any((i) => i.n('returnedQty') < i.n('qty'))) Btn('Kthim malli', () => _return(context, s, changed)),
        if (done && (s.b('couponDue') || kept.any((c) => c.s('status') == 'failed')) && returns.isEmpty && session.canAny(['sales.void', 'settings.manage']) && fiscal.registerIn(session.business, s.s('storeId')) != null)
          Btn('Lësho kupon të ri', () => againCoupon(s).then((_) => changed()).catchError(fail)),
        if (done && tax == null && papers.isEmpty && s.s('doc') != 'monthly' && s.n('total') > 0 && (session.can('pos.sell') || session.can('customers.manage')))
          Btn('Lësho faturë tatimore', () => _invoice(context, s, changed)),
        if (s.has('deliveryNo')) Btn('Printo fletëdërgesën', () => printDelivery(s).catchError(fail), icon: LucideIcons.printer),
        if (papers.where((i) => i.s('kind') == 'invoice').firstOrNull case final i?)
          Btn('Printo A4', () => loadInvoice(i.s('id')).then((x) => printer.printDoc(x.j('doc'), session.businessId)).catchError(fail), icon: LucideIcons.printer, kind: K.primary)
        else if (s.has('doc')) const SizedBox()
        else if (tax == null)
          Btn('Printo', () => printer.receipt(s, session.business, storeOf(s)).catchError(fail), icon: LucideIcons.printer)
        else if (tax.s('status') != 'failed') ...[
          Btn('Shfaq kuponin me QR', () => showCoupon(context, s, tax).catchError(fail), icon: LucideIcons.qrCode),
          Btn(couponPrinted(tax) ? 'Printo kopje' : 'Printo kuponin', () => printCoupon(s, tax).then((_) => changed()).catchError(fail), icon: LucideIcons.printer),
        ],
        if (kept.where((c) => c.i('type') == kCancel && c.s('status') != 'failed').firstOrNull case final c?) Btn('Printo anulimin', () => printCoupon(s, c).catchError(fail), icon: LucideIcons.printer),
      ]),
    ]);
  }

  /// Biznesi e kërkon faturën pas shitjes, ose i mungonin të dhënat kur bleu.
  void _invoice(BuildContext context, J s, void Function() changed) {
    final key = newId(), sells = session.can('pos.sell');
    Future<void> issue(BuildContext m, String customer) async {
      try {
        final r = J.of(await api.call('/invoices/sales/${s.s('id')}', body: {'customerId': customer}, key: key));
        toast('Fatura ${r.s('number')} u lëshua.');
        if (m.mounted) Navigator.pop(m);
        changed();
        if (context.mounted) await showDoc(context, '/invoices/${r.s('id')}');
      } catch (e) {
        fail(e);
      }
    }

    modal<void>(context, 'Faturë tatimore për shitjen #${s.i('number')}', (m) => Fetch(sells ? '/pos/catalog?storeId=${s.s('storeId')}' : '/customers', (_, q) => Load(q, () {
          final l = sells ? q.row!.l('customers') : [for (final c in q.list) if (c.b('company')) c], own = l.where((c) => c.s('id') == s.s('customerId')).firstOrNull;
          return Gap([
            if (s.has('customerId')) Text('Shitja është shënuar te «${s.s('customer')}», prandaj fatura del për të.') else const Text('Për cilin biznes?'),
            BuyerPick(own == null ? l : [own], (c) => unawaited(issue(m, c.s('id'))), create: sells),
          ]);
        })));
  }

  /// Kuponi fiskal i anulimit ose i kthimit, kur shitja kishte kupon fiskal.
  Map<String, dynamic>? _coupon(J s, int type, List<J> items, List<J> payments) {
    final sold = soldCoupon(s);
    if (sold == null || !couponCounts(sold)) return null;
    // Çka ATK-ja nuk e ka pranuar nuk ka nevojë t'i anulohet; për kthim duhet rregulluar së pari.
    if (sold.s('status') == 'failed') {
      if (type == kCancel) return null;
      throw const Fail('Kuponin e kësaj shitjeje ATK-ja nuk e ka pranuar. Lëshoni fillimisht kupon të ri, pastaj kthejeni mallin.');
    }
    if (sold.s('mode') != session.business.s('fiscalMode')) throw const Fail('Kjo shitje ka kupon fiskal të vërtetë. Kthejeni gjendjen te «I vërtetë, te ATK-ja», pastaj bëni kthimin ose anulimin.');
    final reg = fiscal.registerIn(session.business, s.s('storeId'));
    if (reg == null) throw const Fail('Kjo shitje ka kupon fiskal. Kthimin ose anulimin bëjeni në një arkë të regjistruar për kupon fiskal.');
    return fiscal.issue(reg, type, items: items, payments: payments, operator: operatorId(), registered: session.business.b('vatRegistered'), at: api.now, reference: sold.i('no'));
  }

  /// Kuponi i sapo lëshuar i anulimit ose i kthimit: te ATK-ja, pastaj në letër. [served]: serveri e mori veprimin tani.
  Future<void> _issued(J s, Map<String, dynamic> tax, bool served, {J? back}) async {
    try {
      final r = served ? await sendCoupon(tax['id'] as String) : J({'status': 'pending', 'offline': true});
      if (r.s('status') == 'failed') throw Fail('ATK-ja nuk e pranoi kuponin: ${r.sn('error') ?? 'pa arsye'}');
      await printCoupon(s, J({...tax, 'status': r.s('status'), 'offline': r.b('offline')}), back: back, first: true);
    } catch (e) {
      fail(e);
    } finally {
      if (mounted) q.reload();
    }
  }

  /// Artikujt e një kthimi të mëparshëm, dhe sa ishte kthyer para tij.
  J _back(J s, J r) {
    final by = {for (final i in s.l('items')) i.s('id'): i};
    return J({
      ...r.m,
      'items': [for (final x in s.l('returnItems').where((x) => x.s('returnId') == r.s('id'))) {...by[x.s('saleItemId')]!.m, 'qty': x.n('qty'), 'total': x.n('total'), 'discount': 0}],
      'earlier': s.l('returns').where((o) => o.s('createdAt').compareTo(r.s('createdAt')) < 0).fold(0.0, (a, o) => a + o.n('total')),
    });
  }

  /// Shitja e ruajtur në pajisje dhe rreshti i saj në lista, pas një veprimi pa internet.
  void _patchSale(J s, Map<String, dynamic> detail, Map<String, dynamic> row) {
    local.patchCached(session.uid, (p) => p == '/sales/${s.s('id')}', (d) => {...d as Map, ...detail});
    local.patchCached(session.uid, (p) => p.startsWith('/sales?'), (d) => {...d as Map, 'rows': [for (final r in d['rows'] as List) (r as Map)['id'] == s.s('id') ? {...r, ...row} : r]});
  }

  void _return(BuildContext context, J s, void Function() changed) {
    final counts = <String, String>{}, reason = ctl(), reg = TillRef(), rid = newId();
    var method = s.l('payments').any((p) => p.s('method') == 'credit') ? 'credit' : 'cash', restock = true;
    double left(J i) => round3(i.n('qty') - i.n('returnedQty'));
    modal<void>(context, 'Kthim nga shitja #${s.i('number')}', (m) => Live(builder: (_, set) {
          final items = [for (final i in s.l('items')) (i, parseNum(counts[i.s('id')]) ?? 0)].where((x) => x.$2 > 0).toList();
          final total = items.fold(0, (a, x) => a + partOf(x.$1.n('total'), x.$1.n('qty'), x.$1.n('returnedQty'), x.$2));
          return FormBox(submit: 'Kthe ${money(euro(total))}', onSave: () async {
            if (items.isEmpty) throw const Fail('Shkruani sasinë e kthyer.');
            for (final (i, n) in items) {
              if (!byWeight(i.s('unit')) && n != n.roundToDouble() && i.n('qty') == i.n('qty').roundToDouble()) throw Fail('«${i.s('name')}» kthehet me ${i.s('unit')} të plota.');
              if (n > left(i)) throw Fail('«${i.s('name')}»: mund të kthehen deri në ${qty(left(i))} ${i.s('unit')}.');
            }
            final sum = euro(total), why = reason.text.trim();
            final tax = _coupon(s, kReturn, [
              for (final (i, n) in items) J({...i.m, 'qty': n, for (final k in ['total', 'vat', 'discount']) k: euro(partOf(i.n(k), i.n('qty'), i.n('returnedQty'), n))}),
            ], [J({'method': method, 'amount': sum})]);
            final r = await session.act('Kthim nga shitja #${s.i('number')}', '/sales/${s.s('id')}/return', {'id': rid, 'fiscal': tax, 'registerId': method == 'cash' ? reg.id : null, 'reason': reason.text.trim(), 'method': method, 'restock': restock, 'items': [for (final (i, n) in items) {'saleItemId': i.s('id'), 'qty': n}]}, key: rid, total: sum, queued: () {
              final by = {for (final (i, n) in items) i.s('id'): n};
              _patchSale(s, {
                'items': [for (final i in s.l('items')) {...i.m, 'returnedQty': round3(i.n('returnedQty') + (by[i.s('id')] ?? 0))}],
                'returns': [...s.l('returns').map((x) => x.m), {'reason': why, 'createdAt': DateTime.now().toUtc().toIso8601String(), 'userName': session.me.s('name'), 'method': method, 'restock': restock, 'total': sum}],
              }, {'returned': sum + s.l('returns').fold(0.0, (a, x) => a + x.n('total'))});
              if (restock) session.patchStock(s.s('storeId'), {for (final (i, n) in items) i.s('productId'): n});
              if (method == 'credit') session.patchDebt(s.s('customerId'), -sum);
            });
            toast(said(r, 'Kthimi u regjistrua: ${money(r == null ? sum : (r['total'] as num).toDouble())}.'));
            if (tax != null) {
              unawaited(_issued(s, tax, r != null, back: J({
                'items': [for (final (i, n) in items) {...i.m, 'qty': n, 'discount': 0, 'total': euro(partOf(i.n('total'), i.n('qty'), i.n('returnedQty'), n))}],
                'total': sum, 'earlier': s.l('returns').fold(0.0, (a, x) => a + x.n('total')), 'reason': why, 'userName': session.me.s('name'), 'staffNo': session.me.m['staffNo'],
              })));
            }
            if (m.mounted) Navigator.pop(m);
            changed();
          }, children: [
            Tbl<J>([for (final i in s.l('items')) if (left(i) > 0) i], [
              Col('Produkti', (i) => two(i.s('name'), 'deri në ${qty(left(i))} ${i.s('unit')}')),
              Col('Kthehet', (i) => Row(mainAxisSize: MainAxisSize.min, children: [Btn('Krejt', () => set(() => counts[i.s('id')] = numText(left(i))), small: true), const SizedBox(width: 6), Cell('Sasia: ${i.s('name')}', counts[i.s('id')] ?? '', (v) => set(() => counts[i.s('id')] = v), placeholder: '0')]), right: true, w: 190),
            ]),
            Half(Sel('Paratë kthehen', method, [('cash', 'Cash nga arka'), ('card', 'Në kartelë'), if (s.has('customerId')) ('credit', 'Zbritet nga borxhi')], (v) => set(() => method = v))),
            if (method == 'cash') Half(TillField(s.s('storeId'), reg)),
            Txt('Arsyeja', reason, required: true),
            Check('Malli është i mirë dhe kthehet në stok', restock, (v) => set(() => restock = v)),
          ]);
        }));
  }
}

/// Arka e hapur nga e cila dalin (ose hyjnë) paratë.
class TillRef {
  String? id;
}

class TillField extends StatelessWidget {
  const TillField(this.storeId, this.ref, {super.key});
  final String storeId;
  final TillRef ref;
  @override
  Widget build(BuildContext context) => Fetch('/settings/open-registers', (_, q) => Load(q, () {
        final l = q.list.where((r) => r.s('storeId') == storeId).toList();
        if (l.isEmpty) return const Note('Asnjë arkë nuk është e hapur në këtë pikë.');
        if (!l.any((r) => r.s('id') == ref.id)) ref.id = l.first.s('id');
        return Sel('Nga cila arkë', ref.id!, [for (final r in l) (r.s('id'), '${r.s('name')} · ${r.s('store')}')], (v) => ref.id = v);
      }));
}

const kPay = [('cash', 'Cash (jashtë arkës)'), ('till', 'Cash nga arka'), ('bank', 'Bankë'), ('card', 'Kartelë')];

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/session.dart';
import '../shell.dart';
import '../theme.dart';
import '../ui.dart';
import 'edi.dart' show stockList, stockListDue;
import 'hours.dart' show ClockCard;
import 'supply.dart' show readyOrder;
import 'week.dart';

int _days(String d) => DateTime.parse('${d}T00:00:00Z').difference(DateTime.parse('${today()}T00:00:00Z')).inDays;

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});
  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> with Queries {
  late final q = query();
  @override
  Widget build(BuildContext context) {
    q.use('/dashboard${qs({'storeId': session.storeId})}');
    return PageBody(title: 'Mirë se erdhe, ${session.me.s('name').split(' ').first}', onRefresh: q.reload, actions: [if (session.can('pos.sell')) Btn('Hap arkën', () => page.value = 'pos', icon: LucideIcons.shoppingBasket, kind: K.primary)], children: [if (session.me.s('kind') == 'staff') const ClockCard(), Load(q, () => _view(q.row!))]);
  }

  Widget _link(String label, String to) => Btn(label, () => page.value = to, kind: K.ghost, small: true);

  /// Puna që pret, një rresht për secilën, sado produkte që të jenë.
  List<Widget> _waits(J d) {
    Widget row(bool bad, String title, String sub, String label, void Function()? tap) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
          child: Row(children: [
            Container(width: 11, height: 11, decoration: BoxDecoration(shape: BoxShape.circle, color: bad ? context.p.bad : const Color(0xffe2a100))), const SizedBox(width: 13),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: const TextStyle(fontWeight: FontWeight.w600)), if (sub.isNotEmpty) Muted(sub)])),
            if (tap != null) ...[const SizedBox(width: 10), Btn(label, tap, small: true, kind: K.primary)],
          ]),
        );
    final bills = d.has('invoices') ? d.j('invoices') : J({}), owe = bills.l('late'), wait = bills.l('waiting'), stockDay = stockListDue();
    final low = d.has('toOrder') ? d.j('toOrder') : null, exp = d.l('expiring'), late = d.l('late'), count = [for (final x in d.l('count')) if (!x.b('counted')) x];
    return [
      if (count.isNotEmpty)
        row(false, count.length == 1 ? 'Numëro 1 produkt sot' : 'Numëro ${count.length} produkte sot', '${count.take(3).map((x) => x.s('name')).join(', ')}${count.length > 3 ? '…' : ''}', 'Numëro', () => goTo('stock', 'today')),
      if (low != null && low.i('count') > 0)
        row(true, low.i('count') == 1 ? '1 produkt është afër fundit' : '${low.i('count')} produkte janë afër fundit', '${low.ss('names').join(', ')}${low.i('count') > 3 ? '…' : ''}',
            session.can('supply.manage') ? 'Porosit' : 'Shiko', session.can('supply.manage') ? () => readyOrder(context) : () => goTo('stock', 'low')),
      if (exp.firstOrNull case final x?) () {
        final n = _days(x.s('expiryDate')), one = exp.length == 1;
        return row(n < 3, one ? '${x.s('product')} ${n < 0 ? 'ka skaduar' : n == 0 ? 'skadon sot' : n == 1 ? 'skadon nesër' : 'skadon pas $n ditësh'}' : '${exp.length} produkte janë afër skadencës',
            one ? '${qty(x.n('qty'))} ${x.s('unit')} në stok' : '${exp.take(3).map((e) => e.s('product')).toSet().join(', ')}${exp.length > 3 ? '…' : ''}', 'Shiko', () {
          // Skadencat shihen për një pikë: hapet ajo ku skadon i pari.
          if (session.storeId.isEmpty) session.setStore(x.s('storeId'));
          goTo('stock', 'exp');
        });
      }(),
      if (late.firstOrNull case final x?)
        row(true, late.length == 1 ? '${x.s('name')}: ${money(x.n('amount'))} me vonesë' : '${late.length} distributorë presin ${money(late.fold<double>(0, (a, s) => a + s.n('amount')))} me vonesë',
            late.length == 1 ? 'Afati ishte ${fmtDate(x.sn('since'))}' : late.take(3).map((s) => s.s('name')).join(', '), 'Paguaj', () => late.length == 1 ? goTo('supply', 'one', x) : goTo('supply', 'sup')),
      if (wait.firstOrNull case final x?)
        row(wait.any((w) => w.b('late') || w.has('problem')) || _days(x.s('until')) <= 4, wait.length == 1 ? '${x.s('name')} pret faturën: ${money(x.n('total'))}' : '${wait.length} fatura duhen lëshuar',
            x.sn('problem') ?? 'Afati i ligjit është ${fmtDate(x.s('until'))}', 'Lësho', () => goTo('customers', 'waiting')),
      if (owe.firstOrNull case final x?)
        row(true, owe.length == 1 ? '${x.s('name')} nuk ka paguar ${money(x.n('amount'))}' : '${owe.length} biznese nuk kanë paguar ${money(owe.fold<double>(0, (a, s) => a + s.n('amount')))}',
            'Afati ishte ${fmtDate(x.s('since'))}${owe.length == 1 ? '' : ', ${owe.take(3).map((s) => s.s('name')).join(', ')}'}', 'Shiko', () => owe.length == 1 ? goTo('customers', 'one', x) : goTo('customers', 'firms')),
      if (stockDay != null) row(false, 'Lista e stokut më ${fmtDate(stockDay)}', 'Ligji kërkon të jetë gati deri më 10 janar', 'Shkarko', () => stockList(context, stockDay).then((_) {
            if (mounted) setState(() {});
          })),
    ];
  }

  Widget _view(J d) {
    J? o(String k) => d.has(k) ? d.j(k) : null;
    List<J>? l(String k) => d.has(k) ? d.l(k) : null;
    final tills = l('tills'), debt = o('supplierDebt');
    final stats = [
      if (o('today') case final t?) Stat('Shitjet sot', money(t.n('revenue')), sub: '${t.i('sales')} shitje${t.has('profit') ? ', fitimi ${money(t.n('profit'))}' : ''}'),
      if (o('yesterday') case final t?) Stat('Dje', money(t.n('revenue')), sub: '${t.i('sales')} shitje'),
      if (o('month') case final t?) Stat('Ky muaj', money(t.n('revenue')), sub: t.has('profit') ? 'Fitimi bruto ${money(t.n('profit'))}' : '${t.i('sales')} shitje'),
      if (o('mine') case final t?) Stat('Shitjet e mia sot', money(t.n('revenue')), sub: '${t.i('sales')} shitje'),
      if (tills != null) Stat('Në arka tani', money(tills.fold(0.0, (a, t) => a! + t.n('cash'))), sub: tills.isEmpty ? 'Asnjë arkë e hapur' : '${tills.length} arkë e hapur'),
      if (debt != null) Stat('Borxhi ndaj distributorëve', money(debt.n('total')), sub: debt.n('overdue') > 0 ? '${money(debt.n('overdue'))} me vonesë' : 'Asgjë me vonesë', bad: debt.n('overdue') > 0),
      if (o('customerDebt') case final t?) Stat('Na kanë borxh', money(t.n('total'))),
    ];
    final waits = _waits(d);
    return Gap(by: 16, [
      if (waits.isNotEmpty)
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(left: 2, bottom: 7), child: Text('Kërkon vëmendje', style: Theme.of(context).textTheme.titleMedium)),
          Container(
            decoration: BoxDecoration(color: context.p.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: Pal.tag, width: 2)),
            child: Column(children: [for (final (i, w) in waits.indexed) ...[if (i > 0) Divider(height: 1, color: context.p.line), w]]),
          ),
        ]),
      if (o('week') case final w? when w.l('rows').isNotEmpty) WeekPanel(w),
      if (stats.isNotEmpty) Stats(stats),
      Cols([
        if (l('days') case final x?) Panel(title: 'Shitjet, 14 ditët e fundit', actions: [_link('Raportet', 'reports'), _link('Financat', 'finance')], child: Bars([for (final i in x) (label: fmtDate(i.s('day')), short: '${i.s('day').substring(8)}.${i.s('day').substring(5, 7)}', value: i.n('revenue'), note: '${i.i('sales')} shitje')])),
        if (l('top') case final x?) Panel(title: 'Më të shiturat, 7 ditë', child: HBars([for (final t in x) (name: t.s('name'), value: t.n('revenue'), sub: '${qty(t.n('qty'))} ${t.s('unit')}')])),
        if (l('stores') case final x?) Panel(title: 'Pikat e shitjes sot', child: HBars([for (final s in x) (name: s.s('name'), value: s.n('revenue'), sub: '${s.i('sales')} shitje')])),
        if (tills != null && tills.isNotEmpty) Panel(flush: true, title: 'Arkat e hapura', actions: [_link('Mbylljet', 'shifts')], child: Tbl<J>(tills, [Col('Arka', (t) => two(t.s('register'), '${t.s('openedBy')}, ${fmtClock(t.s('openedAt'))}')), Col('Cash tani', (t) => money(t.n('cash')), right: true)])),
        if (l('differences') case final x? when x.isNotEmpty) Panel(flush: true, title: 'Diferencat e fundit në arkë', child: Tbl<J>(x, [Col('Mbyllur', (r) => two(fmtDate(r.sn('closedAt')), '${r.s('register')}, ${r.s('closedBy')}')), Col('Diferenca', (r) => Diff(r.nn('difference')), right: true)])),
        if (l('activity') case final x?) Panel(title: 'Aktivitetet e fundit', actions: [_link('Të gjitha', 'audit')], child: Gap(by: 10, [for (final a in x) two(a.s('summary'), '${a.s('userName')}, ${fmtTime(a.sn('createdAt'))}')])),
      ]),
    ]);
  }
}

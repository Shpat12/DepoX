import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/session.dart';
import '../shell.dart';
import '../ui.dart';
import 'supply.dart' show supplyTab;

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
    return PageBody(title: 'Mirë se erdhe, ${session.me.s('name').split(' ').first}', onRefresh: q.reload, actions: [if (session.can('pos.sell')) Btn('Hap arkën', () => page.value = 'pos', icon: LucideIcons.shoppingBasket, kind: K.primary)], children: [Load(q, () => _view(q.row!))]);
  }

  Widget _link(String label, String to) => Btn(label, () => page.value = to, kind: K.ghost, small: true);

  Widget _view(J d) {
    J? o(String k) => d.has(k) ? d.j(k) : null;
    List<J>? l(String k) => d.has(k) ? d.l(k) : null;
    final many = session.stores.length > 1 && session.storeId.isEmpty, tills = l('tills'), debt = o('supplierDebt');
    final stats = [
      if (o('today') case final t?) Stat('Shitjet sot', money(t.n('revenue')), sub: '${t.i('sales')} shitje${t.has('profit') ? ', fitimi ${money(t.n('profit'))}' : ''}'),
      if (o('yesterday') case final t?) Stat('Dje', money(t.n('revenue')), sub: '${t.i('sales')} shitje'),
      if (o('month') case final t?) Stat('Ky muaj', money(t.n('revenue')), sub: t.has('profit') ? 'Fitimi bruto ${money(t.n('profit'))}' : '${t.i('sales')} shitje'),
      if (o('allTime') case final t?) Stat('Shitjet gjithsej', money(t.n('revenue')), sub: '${t.i('sales')} shitje'),
      if (o('mine') case final t?) Stat('Shitjet e mia sot', money(t.n('revenue')), sub: '${t.i('sales')} shitje'),
      if (tills != null) Stat('Në arka tani', money(tills.fold(0.0, (a, t) => a! + t.n('cash'))), sub: tills.isEmpty ? 'Asnjë arkë e hapur' : '${tills.length} arkë e hapur'),
      if (debt != null) Stat('Borxhi ndaj distributorëve', money(debt.n('total')), sub: debt.n('overdue') > 0 ? '${money(debt.n('overdue'))} me vonesë' : 'Asgjë me vonesë', bad: debt.n('overdue') > 0),
      if (o('customerDebt') case final t?) Stat('Na kanë borxh', money(t.n('total'))),
    ];
    return Gap(by: 16, [
      if (stats.isNotEmpty) Stats(stats),
      Cols([
        if (l('days') case final x?) Panel(title: 'Shitjet, 14 ditët e fundit', actions: [_link('Raportet', 'reports'), _link('Financat', 'finance')], child: Bars([for (final i in x) (label: fmtDate(i.s('day')), short: '${i.s('day').substring(8)}.${i.s('day').substring(5, 7)}', value: i.n('revenue'), note: '${i.i('sales')} shitje')])),
        if (l('top') case final x?) Panel(title: 'Më të shiturat, 7 ditë', child: HBars([for (final t in x) (name: t.s('name'), value: t.n('revenue'), sub: '${qty(t.n('qty'))} ${t.s('unit')}')])),
        if (l('stores') case final x?) Panel(title: 'Pikat e shitjes sot', child: HBars([for (final s in x) (name: s.s('name'), value: s.n('revenue'), sub: '${s.i('sales')} shitje')])),
        if (l('lowStock') case final x?)
          Panel(flush: true, title: 'Afër përfundimit', actions: [if (session.can('supply.manage')) Btn('Krijo porosi', () {
            supplyTab = 'suggest';
            page.value = 'supply';
          }, kind: K.ghost, small: true)], child: Tbl<J>(x.take(8).toList(), [Col('Produkti', (r) => two(r.s('name'), many ? r.s('store') : null)), Col('Stoku', (r) => Pill('${qty(r.n('qty'))} ${r.s('unit')}', r.n('qty') <= 0 ? Tone.bad : Tone.warn), right: true), Col('Minimumi', (r) => qty(r.n('minStock')), right: true)], empty: 'Të gjitha produktet janë mbi minimumin.')),
        if (l('expiring') case final x? when x.isNotEmpty)
          Panel(flush: true, title: 'Afër skadencës', child: Tbl<J>(x.take(8).toList(), [Col('Produkti', (r) => r.s('product')), Col('Sasia', (r) => '${qty(r.n('qty'))} ${r.s('unit')}', right: true), Col('Skadon', (r) {
            final n = _days(r.s('expiryDate'));
            return Pill(n < 0 ? 'Skaduar' : n == 0 ? 'Sot' : 'pas $n ditësh', n < 3 ? Tone.bad : Tone.warn);
          }, right: true)])),
        if (tills != null && tills.isNotEmpty) Panel(flush: true, title: 'Arkat e hapura', actions: [_link('Mbylljet', 'shifts')], child: Tbl<J>(tills, [Col('Arka', (t) => two(t.s('register'), '${t.s('openedBy')}, ${fmtClock(t.s('openedAt'))}')), Col('Cash tani', (t) => money(t.n('cash')), right: true)])),
        if (l('differences') case final x? when x.isNotEmpty) Panel(flush: true, title: 'Diferencat e fundit në arkë', child: Tbl<J>(x, [Col('Mbyllur', (r) => two(fmtDate(r.sn('closedAt')), '${r.s('register')}, ${r.s('closedBy')}')), Col('Diferenca', (r) => Diff(r.nn('difference')), right: true)])),
        if (l('activity') case final x?) Panel(title: 'Aktivitetet e fundit', actions: [_link('Të gjitha', 'audit')], child: Gap(by: 10, [for (final a in x) two(a.s('summary'), '${a.s('userName')}, ${fmtTime(a.sn('createdAt'))}')])),
      ]),
    ]);
  }
}

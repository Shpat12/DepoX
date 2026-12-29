import 'dart:async';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/print.dart';
import '../core/session.dart';
import '../files.dart';
import '../theme.dart';
import '../ui.dart';
import 'care.dart';
import 'edi.dart';

class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key});
  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> with Queries, Wishes {
  @override
  String get wishPage => 'reports';
  @override
  void take(String what, J of) => setState(() {
        tab = what == 'dead' ? 'dead' : 'sales';
        if (what == 'stock') unawaited(Future(() => mounted ? stockList(context) : null));
        if (what != 'dead' && what != 'stock') p = (from: of.s('from'), to: of.s('to'));
      });

  String tab = 'sales', group = 'day', days = '30';
  Period p = (from: today(-29), to: today());
  late final sales = query(), dead = query(), year = query();
  int y = DateTime.now().year;
  bool busyFile = false;
  final costs = session.can('products.cost');

  @override
  Widget build(BuildContext context) {
    sales.use('/reports/sales${qs({'storeId': session.storeId, 'from': p.from, 'to': p.to, 'group': group})}');
    if (tab == 'year') year.use('/reports/year${qs({'storeId': session.storeId, 'year': y})}');
    if (tab == 'dead') dead.use('/reports/dead-stock${qs({'storeId': session.storeId, 'days': days})}');
    return PageBody(title: 'Raportet', onRefresh: switch (tab) { 'dead' => dead.reload, 'year' => year.reload, _ => sales.reload }, children: [
      Seg(tab, [('sales', 'Shitjet'), ('year', 'Viti'), ('dead', 'Malli që nuk lëviz'), if (session.can('audit.view')) ('care', 'Punëtorët'), if (costs) ('saved', 'Kursimet')], (v) => setState(() => tab = v)),
      if (tab == 'sales') ...[
        Wrap(spacing: 10, runSpacing: 10, children: [PeriodPicker(p, (v) => setState(() => p = v)), SizedBox(width: 170, child: Sel('Grupimi', group, const [('day', 'Sipas ditëve'), ('week', 'Sipas javëve'), ('month', 'Sipas muajve'), ('year', 'Sipas viteve')], (v) => setState(() => group = v), bare: true))]),
        if (costs) Wrap(spacing: 9, runSpacing: 9, children: [Btn('Skedari për kontabilistin (Excel)', export, icon: LucideIcons.fileSpreadsheet, busy: busyFile), Btn('Librat për EDI', () => ediBooks(context), icon: LucideIcons.landmark), Btn('Lista e stokut', () => stockList(context), icon: LucideIcons.clipboardList), Btn('Blerjet mbi 500 €', () => bigPurchases(context))]),
        Load(sales, () => _sales(sales.row!)),
      ] else if (tab == 'care') const CareTab() else if (tab == 'saved') const SavedTab() else if (tab == 'year') ...[
        SizedBox(width: 150, child: Sel('Viti', '$y', [for (var x = DateTime.now().year; x >= DateTime.now().year - 6; x--) ('$x', 'Viti $x')], (v) => setState(() => y = int.parse(v)), bare: true)),
        Load(year, () => _year(year.row!)),
      ] else ...[
        Wrap(spacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [const Text('Pa asnjë shitje prej'), SizedBox(width: 150, child: Sel('Ditët', days, [for (final d in [14, 30, 60, 90, 180]) ('$d', '$d ditësh')], (v) => setState(() => days = v), bare: true))]),
        Load(dead, () => Panel(flush: true, child: Tbl<J>(dead.list, [Col('Produkti', (x) => x.s('name')), Col('Pika', (x) => x.s('store'), hide: true), Col('Shitja e fundit', (x) => fmtDate(x.sn('lastSale'))), Col('Stoku', (x) => '${qty(x.n('qty'))} ${x.s('unit')}', right: true), if (costs) Col('Vlera', (x) => money(x.n('value')), right: true)], empty: 'Gjithë malli është në lëvizje.'))),
      ],
    ]);
  }

  Future<void> export() async {
    setState(() => busyFile = true);
    try {
      await saveDoc('kontabilisti-${p.from}-${p.to}.xlsx', await api.download('/reports/accountant${qs({'storeId': session.storeId, 'from': p.from, 'to': p.to})}'));
    } catch (e) {
      fail(e);
    } finally {
      if (mounted) setState(() => busyFile = false);
    }
  }

  /// Krahasimi me të njëjtën periudhë një vit më parë.
  static String? _versus(double now, double before) => before == 0 ? null : '${now >= before ? '+' : '−'}${qty(((now - before).abs() / before.abs() * 1000).round() / 10)}% nga viti i kaluar (${money(before)})';

  Widget _year(J r) {
    const names = ['Janar', 'Shkurt', 'Mars', 'Prill', 'Maj', 'Qershor', 'Korrik', 'Gusht', 'Shtator', 'Tetor', 'Nëntor', 'Dhjetor'];
    final t = r.j('total'), full = t.has('netProfit');
    // Viti që vazhdon nuk krahasohet në përqindje me një vit të plotë.
    String? versus(String now, String before) => y == DateTime.now().year ? 'Krejt viti i kaluar: ${money(t.n(before))}' : _versus(t.n(now), t.n(before));
    final months = r.l('months'), rows = [...months.where((m) => m.n('revenue') != 0 || m.n('lastRevenue') != 0 || m.n('expenses') != 0 || m.n('losses') != 0), t];
    Object sum(J m, String k) => Amount(money(m.n(k)), bold: !m.has('month'), color: k == 'netProfit' && m.n(k) < 0 ? context.p.bad : null);
    return Gap(by: 16, [
      Stats([
        Stat('Shitjet (pa kthimet)', money(t.n('revenue')), sub: versus('revenue', 'lastRevenue') ?? '${t.i('sales')} shitje'), Stat('TVSH e përfshirë', money(t.n('vat'))),
        if (full) ...[Stat('Fitimi bruto', money(t.n('profit'))), Stat('Shpenzimet', money(t.n('expenses'))), Stat('Fitimi neto', money(t.n('netProfit')), bad: t.n('netProfit') < 0, sub: versus('netProfit', 'lastNetProfit'))],
      ]),
      Panel(title: 'Shitjet sipas muajve', child: Bars([for (final m in months) (label: '${names[m.i('month') - 1]} $y', short: names[m.i('month') - 1].substring(0, 3), value: m.n('revenue'), note: '${m.i('sales')} shitje; viti i kaluar ${money(m.n('lastRevenue'))}')])),
      Panel(flush: true, title: 'Pasqyra e vitit $y', child: Tbl<J>(rows, [
        Col('Muaji', (m) => m.has('month') ? names[m.i('month') - 1] : const Text('Gjithsej', style: TextStyle(fontWeight: FontWeight.w700))), Col('Shitjet', (m) => sum(m, 'revenue'), right: true), Col('Viti i kaluar', (m) => sum(m, 'lastRevenue'), right: true), Col('TVSH', (m) => sum(m, 'vat'), right: true, hide: true),
        if (full) ...[Col('Kosto e mallit', (m) => sum(m, 'cost'), right: true, hide: true), Col('Shpenzime', (m) => sum(m, 'expenses'), right: true, hide: true), Col('Humbje', (m) => sum(m, 'losses'), right: true, hide: true), Col('Fitimi neto', (m) => sum(m, 'netProfit'), right: true)],
      ])),
    ]);
  }

  Widget _sales(J r) {
    final t = r.j('totals'), last = r.has('lastYear') ? r.j('lastYear') : J(const {});
    String label(String d) => group == 'year' ? d.substring(0, 4) : group == 'month' ? '${d.substring(5, 7)}.${d.substring(0, 4)}' : group == 'week' ? 'Java nga ${fmtDate(d)}' : fmtDate(d);
    return Gap(by: 16, [
      Stats([Stat('Shitjet (pa kthimet)', money(t.n('revenue')), sub: _versus(t.n('revenue'), last.n('revenue')) ?? '${t.i('sales')} shitje'), Stat('Mesatarja për shitje', money(t.i('sales') > 0 ? t.n('revenue') / t.i('sales') : 0)), if (t.has('profit')) Stat('Fitimi bruto', money(t.n('profit')), sub: _versus(t.n('profit'), last.n('profit'))), for (final x in r.l('payments')) Stat('Paguar: ${kMethods[x.s('method')]}', money(x.n('amount')), sub: 'para kthimeve'), if (r.has('allTime')) Stat('Shitjet gjithsej', money(r.j('allTime').n('revenue')), sub: '${r.j('allTime').i('sales')} shitje, nga dita e parë')]),
      Panel(title: 'Shitjet në kohë', child: Bars([for (final s in r.l('series')) (label: label(s.s('day')), short: group == 'year' ? s.s('day').substring(0, 4) : group == 'month' ? s.s('day').substring(5, 7) : '${s.s('day').substring(8)}.${s.s('day').substring(5, 7)}', value: s.n('revenue'), note: '${s.i('sales')} shitje')])),
      Cols([
        Panel(title: 'Orët më të ngarkuara', child: Bars([for (final h in r.l('hours')) if (h.i('hour') >= 5) (label: '${h.i('hour')}:00–${h.i('hour') + 1}:00', short: '${h.i('hour')}', value: h.n('revenue'), note: '${h.i('sales')} shitje')])),
        Panel(title: 'Sipas kategorive', child: HBars([for (final c in r.l('categories').take(10)) (name: c.s('name'), value: c.n('revenue'), sub: '')])),
        Panel(title: 'Sipas punëtorëve', child: HBars([for (final c in r.l('cashiers')) (name: c.s('name'), value: c.n('revenue'), sub: '${c.i('sales')} shitje')])),
      ]),
      Panel(flush: true, title: 'Produktet më të shitura', child: Tbl<J>(r.l('top'), [Col('Produkti', (x) => x.s('name')), Col('Sasia', (x) => '${qty(x.n('qty'))} ${x.s('unit')}', right: true), Col('Shitjet', (x) => money(x.n('revenue')), right: true), if (costs) Col('Fitimi', (x) => money(x.n('profit')), right: true, hide: true)])),
    ]);
  }
}

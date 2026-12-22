import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/print.dart';
import '../core/session.dart';
import '../ui.dart';

class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key});
  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> with Queries {
  String tab = 'sales', group = 'day', days = '30';
  Period p = (from: today(-29), to: today());
  late final sales = query(), dead = query();
  final costs = session.can('products.cost');

  @override
  Widget build(BuildContext context) {
    sales.use('/reports/sales${qs({'storeId': session.storeId, 'from': p.from, 'to': p.to, 'group': group})}');
    if (tab == 'dead') dead.use('/reports/dead-stock${qs({'storeId': session.storeId, 'days': days})}');
    return PageBody(title: 'Raportet', onRefresh: tab == 'dead' ? dead.reload : sales.reload, children: [
      Seg(tab, const [('sales', 'Shitjet'), ('dead', 'Malli që nuk lëviz')], (v) => setState(() => tab = v)),
      if (tab == 'sales') ...[
        Wrap(spacing: 10, runSpacing: 10, children: [PeriodPicker(p, (v) => setState(() => p = v)), SizedBox(width: 170, child: Sel('Grupimi', group, const [('day', 'Sipas ditëve'), ('week', 'Sipas javëve'), ('month', 'Sipas muajve')], (v) => setState(() => group = v), bare: true))]),
        Load(sales, () => _sales(sales.row!)),
      ] else ...[
        Wrap(spacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [const Text('Pa asnjë shitje prej'), SizedBox(width: 150, child: Sel('Ditët', days, [for (final d in [14, 30, 60, 90, 180]) ('$d', '$d ditësh')], (v) => setState(() => days = v), bare: true))]),
        Load(dead, () => Panel(flush: true, child: Tbl<J>(dead.list, [Col('Produkti', (x) => x.s('name')), Col('Pika', (x) => x.s('store'), hide: true), Col('Shitja e fundit', (x) => fmtDate(x.sn('lastSale'))), Col('Stoku', (x) => '${qty(x.n('qty'))} ${x.s('unit')}', right: true), if (costs) Col('Vlera', (x) => money(x.n('value')), right: true)], empty: 'Gjithë malli është në lëvizje.'))),
      ],
    ]);
  }

  Widget _sales(J r) {
    final t = r.j('totals');
    String label(String d) => group == 'month' ? '${d.substring(5, 7)}.${d.substring(0, 4)}' : group == 'week' ? 'Java nga ${fmtDate(d)}' : fmtDate(d);
    return Gap(by: 16, [
      Stats([Stat('Shitjet', money(t.n('revenue')), sub: '${t.i('sales')} shitje'), Stat('Mesatarja për shitje', money(t.i('sales') > 0 ? t.n('revenue') / t.i('sales') : 0)), if (t.has('profit')) Stat('Fitimi bruto', money(t.n('profit'))), for (final x in r.l('payments')) Stat(kMethods[x.s('method')]!, money(x.n('amount')))]),
      Panel(title: 'Shitjet në kohë', child: Bars([for (final s in r.l('series')) (label: label(s.s('day')), short: group == 'month' ? s.s('day').substring(5, 7) : '${s.s('day').substring(8)}.${s.s('day').substring(5, 7)}', value: s.n('revenue'), note: '${s.i('sales')} shitje')])),
      Cols([
        Panel(title: 'Orët më të ngarkuara', child: Bars([for (final h in r.l('hours')) if (h.i('hour') >= 5) (label: '${h.i('hour')}:00–${h.i('hour') + 1}:00', short: '${h.i('hour')}', value: h.n('revenue'), note: '${h.i('sales')} shitje')])),
        Panel(title: 'Sipas kategorive', child: HBars([for (final c in r.l('categories').take(10)) (name: c.s('name'), value: c.n('revenue'), sub: '')])),
        Panel(title: 'Sipas punëtorëve', child: HBars([for (final c in r.l('cashiers')) (name: c.s('name'), value: c.n('revenue'), sub: '${c.i('sales')} shitje')])),
      ]),
      Panel(flush: true, title: 'Produktet më të shitura', child: Tbl<J>(r.l('top'), [Col('Produkti', (x) => x.s('name')), Col('Sasia', (x) => '${qty(x.n('qty'))} ${x.s('unit')}', right: true), Col('Shitjet', (x) => money(x.n('revenue')), right: true), if (costs) Col('Fitimi', (x) => money(x.n('profit')), right: true, hide: true)])),
    ]);
  }
}

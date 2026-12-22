import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/json.dart';
import '../ui.dart';

const _types = [('', 'Çdo aktivitet'), ('product', 'Produktet dhe çmimet'), ('sale', 'Shitjet'), ('stock', 'Stoku'), ('shift', 'Arka'), ('cash', 'Lëvizje parash'), ('expense', 'Shpenzimet'), ('purchase', 'Pranimet'), ('supplier', 'Distributorët'), ('customer', 'Klientët'), ('staff', 'Punëtorët'), ('role', 'Rolet')];

class AuditPage extends StatefulWidget {
  const AuditPage({super.key});
  @override
  State<AuditPage> createState() => _AuditPageState();
}

class _AuditPageState extends State<AuditPage> with Queries {
  Period p = (from: today(-6), to: today());
  String type = '', user = '';
  late final q = query(), names = query();
  @override
  Widget build(BuildContext context) {
    names.use('/staff/names');
    q.use('/audit${qs({'from': p.from, 'to': p.to, 'type': type, 'userId': user})}');
    return PageBody(title: 'Historia e aktiviteteve', onRefresh: q.reload, children: [
      PeriodPicker(p, (v) => setState(() => p = v)),
      Filters([Sel('Lloji', type, _types, (v) => setState(() => type = v), bare: true), Sel('Punëtori', user, [('', 'Çdo punëtor'), for (final n in names.list) (n.s('id'), n.s('name'))], (v) => setState(() => user = v), bare: true)]),
      Load(q, () => Panel(flush: true, child: Tbl<J>(q.list, [Col('Koha', (a) => two(fmtTime(a.sn('createdAt')), context.mounted && MediaQuery.sizeOf(context).width < 860 ? a.s('userName') : null), w: 150), Col('Kush', (a) => a.s('userName'), hide: true), Col('Çfarë', (a) => a.s('summary'), w: null), Col('Pika', (a) => a.sn('store') ?? '—', hide: true)], empty: 'Asnjë aktivitet për këto filtra.'))),
    ]);
  }
}

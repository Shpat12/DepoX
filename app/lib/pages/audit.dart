import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/json.dart';
import '../core/session.dart' show api;
import '../ui.dart';

const _types = [('', 'Çdo aktivitet'), ('product', 'Produktet dhe çmimet'), ('sale', 'Shitjet'), ('stock', 'Stoku'), ('shift', 'Arka'), ('cash', 'Lëvizje parash'), ('expense', 'Shpenzimet'), ('purchase', 'Pranimet'), ('supplier', 'Distributorët'), ('customer', 'Klientët'), ('staff', 'Punëtorët'), ('role', 'Rolet'), ('fiscal', 'Kuponi fiskal'), ('settings', 'Cilësimet'), ('device', 'Pajisjet'), ('system', 'Versionet e programit')];

class AuditPage extends StatefulWidget {
  const AuditPage({super.key});
  @override
  State<AuditPage> createState() => _AuditPageState();
}

class _AuditPageState extends State<AuditPage> with Queries, Busy {
  /// Çdo rresht mban shenjën e atij para tij: kontrolli tregon a është ndryshuar ose hequr diçka.
  Future<void> check() async {
    final r = J.of(await api.call('/audit/check'));
    if (!mounted) return;
    await modal<void>(context, 'Kontrolli i historisë', (_) => r.has('broken')
        ? Note('Historia është ndryshuar jashtë programit, te rreshti ${r.j('broken').i('no')}${r.j('broken').has('at') ? ' (${fmtTime(r.j('broken').s('at'))})' : ''}. ${r.i('checked')} rreshtat para tij janë në rregull.', bad: true)
        : r.b('protected') ? Text('${r.i('checked')} rreshta, të gjithë në rregull. Asgjë nuk është ndryshuar dhe nuk mungon.') : const Note('Historia nuk mbrohet, sepse serveri nuk e hap dot çelësin e saj.', bad: true));
  }

  Period p = (from: today(-6), to: today());
  String type = '', user = '';
  late final q = query(), names = query();
  @override
  Widget build(BuildContext context) {
    names.use('/staff/names');
    q.use('/audit${qs({'from': p.from, 'to': p.to, 'type': type, 'userId': user})}');
    return PageBody(title: 'Historia e aktiviteteve', onRefresh: q.reload, actions: [Btn('Kontrollo historinë', () => run(check), busy: busy)], children: [
      PeriodPicker(p, (v) => setState(() => p = v)),
      Filters([Sel('Lloji', type, _types, (v) => setState(() => type = v), bare: true), Sel('Punëtori', user, [('', 'Çdo punëtor'), for (final n in names.list) (n.s('id'), n.s('name'))], (v) => setState(() => user = v), bare: true)]),
      Load(q, () => Panel(flush: true, child: Tbl<J>(q.list, [Col('Koha', (a) => two(fmtTime(a.sn('createdAt')), context.mounted && MediaQuery.sizeOf(context).width < 860 ? a.s('userName') : null), w: 150), Col('Kush', (a) => a.s('userName'), hide: true), Col('Çfarë', (a) => a.s('summary'), w: null), Col('Pika', (a) => a.sn('store') ?? '—', hide: true)], empty: 'Asnjë aktivitet për këto filtra.'))),
    ]);
  }
}

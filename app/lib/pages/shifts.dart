import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/dates.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/print.dart';
import '../core/session.dart';
import '../main.dart';
import '../ui.dart';
import 'pos.dart' show newId;

const _moves = {'in': 'Depozitë', 'out': 'Tërheqje', 'expense': 'Shpenzim', 'refund': 'Kthim malli', 'customer_payment': 'Pagesë borxhi', 'supplier_payment': 'Pagesë distributori'};

/// Kthen true kur arka u mbyll.
Future<bool> closeShift(BuildContext context, String id, {Future<void> Function()? before}) async {
  final sum = ctl(), note = ctl(), key = newId();
  final done = await modal<J>(context, 'Mbyll arkën', (m) => FormBox(submit: 'Mbyll arkën', onSave: () async {
        final n = parseNum(sum.text);
        if (n == null || n < 0) throw const Fail('Shkruani shumën e numëruar.');
        if (!await sure(m, [if (n >= 5000) 'Në sirtar u numëruan ${money(n)}. A është shuma e saktë?', if (n == 0) 'Po shkruani se në sirtar nuk ka asnjë para.'])) return;
        await before?.call();
        final r = await session.act('Mbyllje arke, numëruar', '/shifts/$id/close', {'countedCash': n, 'note': orNull(note)}, kind: 'close', key: key, total: n);
        if (m.mounted) Navigator.pop(m, J(r ?? {'later': true, 'countedCash': n}));
      }, children: [
        Txt('Sa para ka realisht në sirtar?', sum, number: true, most: 200000, big: true, required: true, auto: true, placeholder: '0,00', hint: 'Numëroni të gjitha paratë, edhe kusurin e mëngjesit. Diferenca llogaritet pas mbylljes.'),
        Txt('Shënim (opsional)', note),
      ]));
  if (done == null) return false;
  if (done.b('later')) {
    if (context.mounted) {
      await modal<void>(context, 'Arka u mbyll', (m) => Gap([
            PL([('Numëruar', money(done.n('countedCash')), 2)]),
            const Text('Nuk ka internet. Mbyllja u ruajt në këtë pajisje dhe dërgohet vetë pas shitjeve. Raporti dhe diferenca shihen pastaj te «Mbyllja e arkës».'),
            Align(alignment: Alignment.centerRight, child: Btn('Mbaro', () => Navigator.pop(m), kind: K.primary)),
          ]));
    }
    return true;
  }
  if (context.mounted) {
    await modal<void>(context, 'Arka u mbyll', (m) => Gap([
          _Report(done),
          Wrap(alignment: WrapAlignment.end, spacing: 9, runSpacing: 9, children: [Btn('Printo raportin', () => _print(done), icon: LucideIcons.printer), Btn('Mbaro', () => Navigator.pop(m), kind: K.primary)]),
        ]));
  }
  return true;
}

class _Report extends StatelessWidget {
  const _Report(this.d);
  final J d;
  @override
  Widget build(BuildContext context) {
    final t = d.has('totals') ? d.j('totals') : null, c = d.l('cashiers');
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      PL([
        ('Hapur', '${fmtTime(d.sn('openedAt'))}, ${d.s('openedByName')}', 0),
        if (d.has('closedAt')) ('Mbyllur', '${fmtTime(d.sn('closedAt'))}, ${d.s('closedByName')}', 0),
        if (t != null) ('Shitje (${t.i('sales')})', money(t.n('total')), 1),
        for (final p in d.l('payments')) ('– ${kMethods[p.s('method')]}', money(p.n('amount')), 0),
        if (t != null && t.i('returns') > 0) ('Kthime (${t.i('returns')})', money(-t.n('returned')), 0),
        if (t != null && t.i('voids') > 0) ('Anulime (${t.i('voids')})', money(t.n('voided')), 0),
        ('Fillimi i arkës', money(d.n('openingFloat')), 0),
        for (final m in d.l('movements')) ('${_moves[m.s('type')]}${m.sn('note') == null ? '' : ': ${m.s('note')}'}', Diff(m.n('amount')), 0),
        if (!d.b('blind')) ('Duhet të jetë në arkë', money(d.n('expectedCash')), 1),
        if (d.has('closedAt')) ...[('Numëruar', money(d.n('countedCash')), 1), ('Diferenca', Diff(d.nn('difference')), 2)],
      ]),
      if (d.b('blind')) const Muted('Shuma e pritur shfaqet pasi të numëroni paratë dhe të mbyllni arkën.'),
      if (d.sn('note') case final n?) Muted('Shënim: $n', small: false),
      if (c.length > 1) PL([for (final x in c) ('${x.s('name')} (${x.i('sales')})', money(x.n('total')), 0)]),
    ]);
  }
}

Future<void> _lines(String title, List<PLine> rows) => printer.lines([PLine.center(session.business.s('name'), big: true), PLine.center(title), const PLine.rule(), ...rows], title).catchError(fail);

Future<void> _print(J d) => _lines('Mbyllja e arkës', [
      PLine(d.s('register')), PLine('Hapur', fmtTime(d.sn('openedAt'))), PLine('Mbyllur', fmtTime(d.sn('closedAt'))), PLine('Arkëtari', d.s('openedByName')), const PLine.rule(),
      if (d.has('totals')) PLine('Shitje (${d.j('totals').i('sales')})', money(d.j('totals').n('total'))),
      for (final p in d.l('payments')) PLine(kMethods[p.s('method')]!, money(p.n('amount'))),
      PLine('Fillimi', money(d.n('openingFloat'))), for (final m in d.l('movements')) PLine(_moves[m.s('type')]!, money(m.n('amount'))), const PLine.rule(),
      PLine('Sipas sistemit', money(d.n('expectedCash'))), PLine('Numëruar', money(d.n('countedCash'))), PLine('Diferenca', money(d.n('difference'))),
    ]);

class ShiftsPage extends StatefulWidget {
  const ShiftsPage({super.key});
  @override
  State<ShiftsPage> createState() => _ShiftsPageState();
}

class _ShiftsPageState extends State<ShiftsPage> with Queries {
  final manage = session.can('shifts.manage');
  late String tab = manage ? 'day' : 'list';
  Period p = (from: today(-6), to: today());
  String date = today();
  late final list = query(), day = query();

  @override
  Widget build(BuildContext context) => PageBody(title: 'Mbyllja e arkës', onRefresh: tab == 'day' ? day.reload : list.reload, children: [
        if (manage) Seg(tab, const [('day', 'Raporti ditor'), ('list', 'Turnet e arkës')], (v) => setState(() => tab = v)),
        ...tab == 'day' ? _day(context) : _list(context),
      ]);

  List<Widget> _list(BuildContext context) {
    final q = list.use('/shifts${qs({'storeId': session.storeId, 'from': p.from, 'to': p.to})}');
    Object m(double? v) => v == null ? '—' : money(v);
    return [
      PeriodPicker(p, (v) => setState(() => p = v)),
      Load(q, () => Panel(flush: true, child: Tbl<J>(q.list, [
            Col('Hapur', (s) => fmtTime(s.sn('openedAt'))), Col('Arka', (s) => two(s.s('register'), session.stores.length > 1 ? s.s('store') : null)), Col('Arkëtari', (s) => s.s('openedBy')),
            Col('Shitje', (s) => m(s.nn('sales')), right: true, hide: true), Col('Sistemi', (s) => m(s.nn('expectedCash')), right: true, hide: true), Col('Reale', (s) => m(s.nn('countedCash')), right: true, hide: true),
            Col('Diferenca', (s) => s.has('closedAt') ? Diff(s.nn('difference')) : const Pill('E hapur', Tone.good), right: true),
          ], onRow: _open, empty: 'Asnjë turn në këtë periudhë.'))),
    ];
  }

  void _open(J s) => modal<void>(context, '${s.s('register')}, ${fmtDate(s.sn('openedAt'))}', (m) => Fetch('/shifts/${s.s('id')}', (_, q) => Load(q, () {
            final d = q.row!;
            return Gap([
              _Report(d),
              Align(alignment: Alignment.centerRight, child: d.has('closedAt') ? Btn('Printo', () => _print(d), icon: LucideIcons.printer) : Btn('Mbyll arkën', () async {
                Navigator.pop(m);
                if (await closeShift(context, s.s('id'))) list.reload();
              }, kind: K.primary)),
            ]);
          })));

  List<Widget> _day(BuildContext context) {
    final store = session.store;
    final q = day.use('/reports/day${qs({'storeId': store.s('id'), 'date': date})}');
    final r = q.row;
    double sum(String m) => r?.l('payments').where((p) => p.s('method') == m).fold(0.0, (a, p) => a! + p.n('amount')) ?? 0;
    double all(String k, String f) => r?.l(k).fold(0.0, (a, x) => a! + x.n(f)) ?? 0;
    final returned = all('returns', 'total'), spent = all('expenses', 'amount');
    return [
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Btn('Dje', () => setState(() => date = today(-1))), Btn('Sot', () => setState(() => date = today())), DateField('Data', date, (d) => setState(() => date = d), bare: true, last: today()),
        if (session.stores.length > 1 && session.storeId.isEmpty) Muted(store.s('name')),
        Btn('Printo', r == null ? null : () {
          final t = r.j('totals');
          _lines('Raporti ditor', [
            PLine('Data', fmtDate(r.s('date'))), PLine('Pika', store.s('name')), PLine('Shitje', '${t.i('sales')}'), PLine('Totali', money(t.n('total'))), for (final p in r.l('payments')) PLine(kMethods[p.s('method')]!, money(p.n('amount'))),
            PLine('Zbritje', money(t.n('discount'))), PLine('TVSH', money(t.n('vat'))), PLine('Kthime', money(returned)), PLine('Anulime', money(t.n('voided'))), PLine('Shpenzime', money(spent)), const PLine.rule(),
            for (final c in r.l('cashiers')) PLine(c.s('name'), money(c.n('total'))),
            for (final s in r.l('shifts')) if (s.has('closedAt')) ...[const PLine.rule(), PLine('${s.s('register')} sistemi', money(s.n('expectedCash'))), PLine('${s.s('register')} reale', money(s.n('countedCash'))), PLine('Diferenca', money(s.n('difference')))],
          ]);
        }, icon: LucideIcons.printer),
      ]),
      Load(q, () {
        final t = r!.j('totals');
        return Gap(by: 14, [
          Stats([
            Stat('Shitjet', money(t.n('total')), sub: '${t.i('sales')} shitje, ${qty(t.n('items'))} njësi'), Stat('Cash', money(sum('cash'))), Stat('Kartelë', money(sum('card'))), Stat('Me borxh', money(sum('credit'))),
            Stat('Kthime dhe anulime', money(returned), sub: t.i('voids') > 0 ? '${t.i('voids')} anulime, ${money(t.n('voided'))}' : 'Asnjë anulim'), Stat('Shpenzime', money(spent)), Stat('Diferenca në arkë', Diff(all('shifts', 'difference'), size: 22, bold: true)),
          ]),
          Cols([
            Panel(title: 'Sipas punëtorëve', flush: true, child: Tbl<J>(r.l('cashiers'), [Col('Punëtori', (c) => c.s('name')), Col('Shitje', (c) => c.i('sales'), right: true), Col('Vlera', (c) => money(c.n('total')), right: true)], empty: 'Asnjë shitje.')),
            Panel(title: 'Barazimi i arkave', flush: true, child: Tbl<J>(r.l('shifts'), [Col('Arka', (s) => s.s('register')), Col('Sistemi', (s) => s.has('expectedCash') ? money(s.n('expectedCash')) : 'E hapur', right: true), Col('Reale', (s) => s.has('countedCash') ? money(s.n('countedCash')) : '—', right: true), Col('Diferenca', (s) => Diff(s.nn('difference')), right: true)], empty: 'Asnjë arkë e hapur këtë ditë.')),
          ]),
        ]);
      }),
    ];
  }
}

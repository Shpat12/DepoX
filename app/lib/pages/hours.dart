import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/dates.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/print.dart';
import '../core/session.dart';
import '../ui.dart';
import 'pos.dart' show newId;
import 'sales.dart';

String hoursText(num minutes) => minutes % 60 == 0 ? '${minutes ~/ 60} orë' : '${minutes ~/ 60} orë ${(minutes % 60).toInt()} min';
const _months = ['Janar', 'Shkurt', 'Mars', 'Prill', 'Maj', 'Qershor', 'Korrik', 'Gusht', 'Shtator', 'Tetor', 'Nëntor', 'Dhjetor'];
String monthName(String month) => '${_months[int.parse(month.substring(5, 7)) - 1]} ${month.substring(0, 4)}';

/// Muajt e fundit, si zgjedhje: vlera është dita e parë.
List<(String, String)> lastMonths(int n) => [for (var i = 0; i < n; i++) if (isoDate(DateTime(DateTime.now().year, DateTime.now().month - i)) case final m) (m, monthName(m))];

/// Hyrja dhe dalja e punëtorit, te kryefaqja e tij.
class ClockCard extends StatefulWidget {
  const ClockCard({super.key});
  @override
  State<ClockCard> createState() => _ClockCardState();
}

class _ClockCardState extends State<ClockCard> with Queries, Busy {
  late final q = query();
  @override
  Widget build(BuildContext context) {
    q.use('/staff/clock');
    final d = q.row;
    if (d == null) return const SizedBox.shrink();
    final since = d.sn('since');
    Future<void> mark(bool into) => run(() async {
          final id = newId();
          final r = await session.act(into ? 'Fillimi i punës' : 'Mbarimi i punës', '/staff/clock', {'id': id, 'in': into, 'storeId': session.store.s('id')}, key: id, queued: () {
            final worked = since == null ? 0 : api.now.difference(DateTime.parse(since)).inMinutes;
            local.patchCached(session.uid, (p) => p == '/staff/clock', (x) => {...x as Map, 'since': into ? api.now.toUtc().toIso8601String() : null, 'minutes': ((x['minutes'] as num?) ?? 0) + (into ? 0 : worked)});
          });
          toast(said(r, into ? 'Fillimi i punës u shënua.' : 'Mbarimi i punës u shënua.'));
          q.reload();
        });
    return Panel(child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 14, runSpacing: 10, children: [
      two(since == null ? 'Puna ende nuk ka filluar' : 'Në punë prej ${fmtTime(since)}', 'Këtë muaj ${hoursText(d.i('minutes'))}'),
      since == null ? Btn('Fillo punën', () => mark(true), icon: LucideIcons.logIn, kind: K.primary, busy: busy) : Btn('Mbaro punën', () async {
              if (await ask(context, 'Mbaro punën', text: 'Dalja shënohet tani, ${fmtClock(api.now.toIso8601String())}.', submit: 'Mbaro punën', onOk: (_) async {})) await mark(false);
            }, icon: LucideIcons.logOut, busy: busy),
    ]));
  }
}

/// Orët, rrogat dhe paradhëniet e të gjithë punëtorëve për një muaj.
class HoursTab extends StatefulWidget {
  const HoursTab({super.key});
  @override
  State<HoursTab> createState() => _HoursTabState();
}

class _HoursTabState extends State<HoursTab> with Queries {
  late final q = query();
  String month = lastMonths(1).first.$1;

  @override
  Widget build(BuildContext context) {
    q.use('/staff/pay?month=$month');
    return Gap(by: 14, [
      Align(alignment: Alignment.centerLeft, child: SizedBox(width: 210, child: Sel('Muaji', month, lastMonths(13), (v) => setState(() => month = v), bare: true))),
      Load(q, () {
        final rows = q.list;
        int sum(String k) => rows.fold(0, (a, r) => a + cents(r.n(k)));
        return Gap(by: 14, [
          Stats([Stat('Për t’u paguar', money(euro(rows.fold(0, (a, r) => a + (r.n('left') > 0 ? cents(r.n('left')) : 0))))), Stat('Paradhënie', money(euro(sum('advance')))), Stat('Rroga të paguara', money(euro(sum('wage')))), Stat('Orë gjithsej', hoursText(rows.fold<int>(0, (a, r) => a + r.i('minutes'))))]),
          Panel(flush: true, child: Tbl<J>(rows, [
            Col('Punëtori', (r) => two(r.s('name'), !r.has('kind') ? 'Rroga e pashkruar' : r.s('kind') == 'month' ? '${money(r.n('amount'))} në muaj' : '${money(r.n('amount'))} në orë')),
            Col('Orët', (r) => Wrap(spacing: 6, runSpacing: 4, alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, children: [Text(hoursText(r.i('minutes'))), if (r.i('long') > 0) const Pill('Harroi daljen?', Tone.warn) else if (r.b('open')) const Pill('Në punë', Tone.good)]), right: true),
            Col('Mori', (r) => money(euro(cents(r.n('advance')) + cents(r.n('wage')))), right: true, hide: true),
            Col('I takojnë', (r) => r.has('left') ? Amount(money(r.n('left')), bold: true) : '—', right: true),
          ], onRow: person, empty: 'Shtoni punëtorët te «Llogaritë».')),
          const Muted('Orët i shënon secili te kryefaqja e vet, me «Fillo punën» dhe «Mbaro punën». Tatimi dhe pensioni nuk llogariten këtu; për to pyetni kontabilistin.'),
        ]);
      }),
    ]);
  }

  void person(J row) => modal<void>(context, '${row.s('name')}, ${monthName(month)}', wide: true, (m) => Fetch('/staff/${row.s('id')}/hours?month=$month', (context, d) => Load(d, () {
            final now = q.list.where((x) => x.s('id') == row.s('id')).firstOrNull ?? row;
            Future<void> again() async {
              try {
                q.data = (await api.read('/staff/pay?month=$month')).data;
              } catch (e) {
                fail(e);
              }
              if (mounted) setState(() {});
              d.reload(); // rindërton dritaren me shifrat e reja
            }

            return Gap([
              if (now.has('due')) PL([(now.s('kind') == 'month' ? 'Rroga e muajit' : '${hoursText(now.i('minutes'))} × ${money(now.n('amount'))}', money(now.n('due')), 0), ('Paradhënie', money(-now.n('advance')), 0), ('Paguar', money(-now.n('wage')), 0), ('I takojnë', Amount(money(now.n('left')), bold: true), 2)]),
              Wrap(spacing: 9, runSpacing: 9, children: [
                if (session.can('expenses.manage')) ...[Btn('Jep paradhënie', () => pay(m, now, true, again), icon: LucideIcons.handCoins), Btn('Paguaj rrogën', now.n('left') > 0 ? () => pay(m, now, false, again) : null, kind: K.primary)],
                Btn(now.has('kind') ? 'Ndrysho rrogën' : 'Shkruaj rrogën', () => wage(m, now, again)), Btn('Shto orë', () => entry(m, now, null, again), icon: LucideIcons.plus),
              ]),
              if (d.row!.l('payments').isNotEmpty) Tbl<J>(d.row!.l('payments'), [Col('Data', (p) => fmtDate(p.sn('spentOn'))), Col('Lloji', (p) => p.s('staffKind') == 'advance' ? 'Paradhënie' : 'Rrogë'), Col('Mënyra', (p) => kMethods[p.s('method')], hide: true), Col('Shuma', (p) => money(p.n('amount')), right: true)]),
              Tbl<J>(d.row!.l('hours'), [
                Col('Hyrja', (h) => fmtTime(h.sn('startedAt'))), Col('Dalja', (h) => h.has('endedAt') ? fmtTime(h.sn('endedAt')) : const Pill('Në punë', Tone.good)),
                Col('Orë', (h) => h.has('endedAt') ? hoursText(DateTime.parse(h.s('endedAt')).difference(DateTime.parse(h.s('startedAt'))).inSeconds / 60 ~/ 1) : '—', right: true), Col('Shënuar', (h) => h.sn('editedBy') ?? 'vetë', hide: true),
              ], onRow: (h) => entry(m, now, h, again), empty: 'Asnjë orë në këtë muaj.'),
            ]);
          })));

  void wage(BuildContext context, J r, Future<void> Function() done) {
    final sum = ctl(numText(r.nn('amount')));
    var kind = r.sn('kind') ?? 'month';
    modal<void>(context, 'Rroga e ${r.s('name')}', (m) => Live(builder: (_, set) => FormBox(extra: !r.has('kind') ? null : Btn('Hiqe', () async {
          try {
            await api.call('/staff/${r.s('id')}/pay', method: 'PUT', body: {});
            if (m.mounted) Navigator.pop(m);
            await done();
          } catch (e) {
            fail(e);
          }
        }, kind: K.danger), onSave: () async {
          final n = parseNum(sum.text) ?? 0;
          if (n <= 0) throw const Fail('Shkruani shumën.');
          if (!await sure(m, [if (kind == 'hour' && n >= 50) '${money(n)} për një orë. A është shuma e saktë?', if (kind == 'month' && n < 50) '${money(n)} për një muaj. A mos është pagesa për orë?'])) return;
          await api.call('/staff/${r.s('id')}/pay', method: 'PUT', body: {'kind': kind, 'amount': n});
          toast('U ruajt.');
          if (m.mounted) Navigator.pop(m);
          await done();
        }, children: [Half(Sel('Paguhet', kind, const [('month', 'Për muaj'), ('hour', 'Për orë')], (v) => set(() => kind = v))), Half(Txt(kind == 'month' ? 'Shuma në muaj' : 'Shuma në orë', sum, number: true, most: 99999, required: true, auto: true, hint: 'Neto, sa merr në dorë'))])));
  }

  void pay(BuildContext context, J r, bool advance, Future<void> Function() done) {
    final id = newId(), sum = ctl(advance ? '' : numText(r.n('left'))), note = ctl(), reg = TillRef(), store = session.store.s('id');
    var method = 'till';
    modal<void>(context, '${advance ? 'Paradhënie' : 'Rroga'}: ${r.s('name')}', (m) => Live(builder: (_, set) => FormBox(submit: 'Regjistro', onSave: () async {
          final n = parseNum(sum.text) ?? 0;
          if (n <= 0) throw const Fail('Shkruani shumën.');
          if (!await sure(m, [if (r.has('left') && cents(n) > cents(r.n('left'))) 'Po jepni ${money(n)}, por për këtë muaj i takojnë edhe ${money(r.n('left'))}.', if (method == 'till' || method == 'cash') 'Ligji kërkon që paga t’i paguhet punëtorit përmes bankës (ligji 08/L-257, neni 6.13). Po e jepni me para në dorë.'])) return;
          final x = await session.act('${advance ? 'Paradhënie' : 'Rroga'}: ${r.s('name')}', '/expenses', {
            'id': id, 'storeId': store, 'category': 'Pagat', 'amount': n, 'method': method, 'registerId': method == 'till' ? reg.id : null, 'spentOn': today(), 'note': orNull(note), 'staffId': r.s('id'), 'staffKind': advance ? 'advance' : 'wage', 'forMonth': month,
          }, key: id, total: n);
          toast(said(x, 'Pagesa u regjistrua te shpenzimet.'));
          if (m.mounted) Navigator.pop(m);
          await done();
        }, children: [
          Half(Txt('Shuma', sum, number: true, required: true, auto: true, placeholder: '0,00')), Half(Sel('Paguar me', method, kPay, (v) => set(() => method = v))), if (method == 'till') TillField(store, reg), Txt('Shënim', note),
          const Muted('Hyn vetë te Financat si «Pagat». Mos e shkruani edhe një herë te shpenzimet.'),
        ])));
  }

  void entry(BuildContext context, J r, J? h, Future<void> Function() done) {
    final id = h?.s('id') ?? newId(), a = h == null ? null : DateTime.parse(h.s('startedAt')).toLocal(), b = h?.sn('endedAt') == null ? null : DateTime.parse(h!.s('endedAt')).toLocal();
    String clock(DateTime? t) => t == null ? '' : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final from = ctl(clock(a)), to = ctl(clock(b)), note = ctl(h?.s('note')), seconds = {clock(a): a, clock(b): b};
    var day = a == null ? (today().startsWith(month.substring(0, 7)) ? today() : month) : isoDate(a);
    DateTime? read(String t) {
      final x = RegExp(r'^(\d{1,2})[:.](\d{2})$').firstMatch(t.trim()), k = x == null ? null : (int.parse(x[1]!), int.parse(x[2]!));
      if (k == null || k.$1 > 23 || k.$2 > 59) return null;
      final d = DateTime.parse(day), old = seconds[t.trim()];
      return DateTime(d.year, d.month, d.day, k.$1, k.$2, old?.second ?? 0);
    }

    modal<void>(context, h == null ? 'Shto orë: ${r.s('name')}' : 'Orët e ${r.s('name')}', (m) => Live(builder: (_, set) => FormBox(extra: h == null ? null : Btn('Fshi', () async {
          if (await ask(m, 'Fshi këtë ditë pune', text: 'Mbetet e shënuar te historia.', submit: 'Fshi', onOk: (_) => api.call('/staff/hours/$id', method: 'DELETE')) && m.mounted) {
            Navigator.pop(m);
            await done();
          }
        }, kind: K.danger), onSave: () async {
          final s = read(from.text);
          var e = read(to.text);
          if (s == null || e == null) throw const Fail('Shkruani orën si 08:00.');
          // Ndërrimi i natës mbaron ditën tjetër.
          if (!e.isAfter(s)) e = DateTime(e.year, e.month, e.day + 1, e.hour, e.minute, e.second);
          if (!await sure(m, [if (e.difference(s).inHours >= 14) 'Janë ${hoursText(e.difference(s).inMinutes)} pa ndërprerje. A është e saktë?'])) return;
          await api.call('/staff/hours${h == null ? '' : '/$id'}', method: h == null ? 'POST' : 'PUT', body: {'id': id, 'userId': r.s('id'), 'storeId': h?.s('storeId') ?? session.store.s('id'), 'startedAt': s.toUtc().toIso8601String(), 'endedAt': e.toUtc().toIso8601String(), 'note': orNull(note)});
          toast('Orët u ruajtën.');
          if (m.mounted) Navigator.pop(m);
          await done();
        }, children: [
          DateField('Dita', day, (v) => set(() => day = v), last: today()), Half(Txt('Hyrja', from, required: true, plain: true, placeholder: '08:00')), Half(Txt('Dalja', to, required: true, plain: true, placeholder: '16:00', hint: 'Më herët se hyrja = ditën tjetër')), Txt('Shënim', note),
        ])));
  }
}

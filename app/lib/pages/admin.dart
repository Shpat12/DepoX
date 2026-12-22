import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/session.dart';
import '../ui.dart';
import 'pos.dart' show newId;

bool _expired(J b) => b.has('paidUntil') && b.s('paidUntil').compareTo(today()) < 0;
Widget _state(J b) => b.s('status') == 'suspended' ? const Pill('Çaktivizuar', Tone.bad) : _expired(b) ? const Pill('Skaduar', Tone.warn) : const Pill('Aktiv', Tone.good);

class AdminPage extends StatefulWidget {
  const AdminPage({super.key});
  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> with Queries {
  late final q = query();
  String text = '';
  @override
  Widget build(BuildContext context) {
    q.use('/admin/businesses');
    final l = q.list, s = text.trim().toLowerCase();
    return PageBody(title: 'Marketet', onRefresh: q.reload, actions: [Btn('Market i ri', create, icon: LucideIcons.plus, kind: K.primary)], children: [
      Stats([
        Stat('Gjithsej', l.length), Stat('Aktive', l.where((x) => x.s('status') == 'active' && !_expired(x)).length), Stat('Skadojnë brenda 14 ditësh', l.where((x) => x.has('paidUntil') && !_expired(x) && x.s('paidUntil').compareTo(today(14)) <= 0).length), Stat('Të skaduara', l.where(_expired).length),
      ]),
      SearchBox('Marketi ose pronari', (v) => setState(() => text = v)),
      Load(q, () => Panel(flush: true, child: Tbl<J>([for (final x in l) if ('${x.s('name')} ${x.s('ownerName')} ${x.s('ownerUsername')}'.toLowerCase().contains(s)) x], [
            Col('Marketi', (x) => two(x.s('name'), '${x.s('ownerName')} (${x.s('ownerUsername')})')), Col('Pika', (x) => x.i('stores'), right: true, hide: true), Col('Përdorues', (x) => x.i('users'), right: true, hide: true), Col('Aktiv së fundi', (x) => fmtTime(x.sn('lastSeen')), hide: true),
            Col('Abonimi deri', (x) => fmtDate(x.sn('paidUntil'))), Col('Statusi', _state),
          ], onRow: detail, empty: 'Asnjë market ende.'))),
    ]);
  }

  void create() {
    final name = ctl(), owner = ctl(), phone = ctl(), address = ctl(), login = ctl(), pass = ctl(), trial = ctl('1'), key = newId();
    modal<void>(context, 'Market i ri', (m) => FormBox(submit: 'Krijo marketin', onSave: () async {
          await api.call('/admin/businesses', body: {'name': name.text.trim(), 'phone': orNull(phone), 'address': orNull(address), 'ownerName': owner.text.trim(), 'username': login.text.trim(), 'password': pass.text, 'trialMonths': parseNum(trial.text)?.round() ?? 0}, key: key);
          toast('Marketi u krijua.');
          if (m.mounted) Navigator.pop(m);
          q.reload();
        }, children: [
          Half(Txt('Emri i marketit', name, required: true, auto: true)), Half(Txt('Pronari', owner, required: true)), Half(Txt('Telefoni', phone)), Half(Txt('Adresa', address)), Half(Txt('Përdoruesi i pronarit', login, required: true, plain: true)),
          Half(Txt('Fjalëkalimi fillestar', pass, required: true, plain: true, min: 8, hint: 'Pronari e ndryshon në kyçjen e parë')), Half(Txt('Muaj prove', trial, number: true)),
        ]));
  }

  void detail(J b) {
    final url = '/admin/businesses/${b.s('id')}', off = b.s('status') == 'active', months = ctl('1'), sum = ctl(), note = ctl();
    var until = b.sn('paidUntil'), key = newId();
    modal<void>(context, b.s('name'), wide: true, (m) => Fetch('$url/payments', (context, p) => Gap([
              Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [_state(b), Muted('Pronari ${b.s('ownerName')}, përdoruesi ${b.s('ownerUsername')}. Abonimi deri më ${fmtDate(until)}.', small: false)]),
              const Head2('Regjistro pagesë abonimi'),
              FormBox(cancel: false, submit: 'Regjistro dhe zgjat', onSave: () async {
                final r = J.of(await api.call('$url/payments', body: {'months': parseNum(months.text)?.round(), 'amount': parseNum(sum.text), 'note': orNull(note)}, key: key));
                key = newId();
                until = r.sn('paidUntil');
                toast('Abonimi vlen deri më ${fmtDate(until)}.');
                months.text = '1';
                sum.clear();
                note.clear();
                p.reload();
                q.reload();
              }, children: [Half(Txt('Muaj', months, number: true, required: true)), Half(Txt('Shuma', sum, number: true, required: true, placeholder: '0,00')), Txt('Shënim', note)]),
              Load(p, () => Tbl<J>(p.list, [Col('Data', (x) => fmtDate(x.sn('createdAt'))), Col('Muaj', (x) => x.i('months'), right: true), Col('Vlen deri', (x) => fmtDate(x.sn('paidUntil'))), Col('Shuma', (x) => money(x.n('amount')), right: true)], empty: 'Asnjë pagesë ende.')),
              Wrap(alignment: WrapAlignment.end, spacing: 9, runSpacing: 9, children: [
                Btn('Fjalëkalim i ri për pronarin', () => ask(m, 'Fjalëkalim i ri për ${b.s('ownerUsername')}', label: 'Fjalëkalimi i përkohshëm (së paku 8 shenja)', submit: 'Vendos', secret: true, min: 8, onOk: (v) async {
                      await api.call('$url/reset-owner', body: {'password': v});
                      toast('Fjalëkalimi u vendos.');
                    })),
                Btn(off ? 'Çaktivizo marketin' : 'Aktivizo marketin', () async {
                  final ok = await ask(m, off ? 'Çaktivizo «${b.s('name')}»' : 'Aktivizo «${b.s('name')}»', submit: off ? 'Çaktivizo' : 'Aktivizo',
                      text: off ? 'Të gjithë përdoruesit e tij dalin menjëherë dhe nuk mund të kyçen. Të dhënat ruhen.' : 'Përdoruesit mund të kyçen përsëri.', onOk: (_) => api.call('$url/status', method: 'PUT', body: {'status': off ? 'suspended' : 'active'}));
                  if (ok && m.mounted) {
                    Navigator.pop(m);
                    q.reload();
                  }
                }, kind: off ? K.danger : K.primary),
              ]),
            ])));
  }
}

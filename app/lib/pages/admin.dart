import 'dart:math';

import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/session.dart';
import '../core/spare.dart';
import '../ui.dart';
import 'pos.dart' show newId;
import 'safety.dart' show pickCopy;

bool _expired(J b) => b.has('paidUntil') && b.s('paidUntil').compareTo(today()) < 0;
Widget _state(J b) => b.s('status') == 'suspended' ? const Pill('Çaktivizuar', Tone.bad) : _expired(b) ? const Pill('Skaduar', Tone.warn) : const Pill('Aktiv', Tone.good);

class AdminPage extends StatefulWidget {
  const AdminPage({super.key});
  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> with Queries {
  late final q = query(), saved = query();
  String text = '';
  @override
  Widget build(BuildContext context) {
    q.use('/admin/businesses');
    saved.use('/admin/backups');
    final l = q.list, s = text.trim().toLowerCase();
    return PageBody(title: 'Marketet', onRefresh: q.reload, actions: [Btn('Rikthe nga kopja', restore, icon: LucideIcons.upload), Btn('Market i ri', create, icon: LucideIcons.plus, kind: K.primary)], children: [
      Stats([
        Stat('Gjithsej', l.length), Stat('Aktive', l.where((x) => x.s('status') == 'active' && !_expired(x)).length), Stat('Skadojnë brenda 14 ditësh', l.where((x) => x.has('paidUntil') && !_expired(x) && x.s('paidUntil').compareTo(today(14)) <= 0).length), Stat('Të skaduara', l.where(_expired).length),
      ]),
      SearchBox('Marketi ose pronari', (v) => setState(() => text = v)),
      Load(q, () => Panel(flush: true, child: Tbl<J>([for (final x in l) if ('${x.s('name')} ${x.s('ownerName')} ${x.s('ownerUsername')}'.toLowerCase().contains(s)) x], [
            Col('Marketi', (x) => two(x.s('name'), '${x.s('ownerName')} (${x.s('ownerUsername')})')), Col('Pika', (x) => x.i('stores'), right: true, hide: true), Col('Përdorues', (x) => x.i('users'), right: true, hide: true), Col('Aktiv së fundi', (x) => fmtTime(x.sn('lastSeen')), hide: true),
            Col('Abonimi deri', (x) => fmtDate(x.sn('paidUntil'))), Col('Statusi', _state),
          ], onRow: detail, empty: 'Asnjë market ende.'))),
      Load(saved, () => _backups(saved.row!)),
    ]);
  }

  static const _kinds = {'databaza': 'Kopja e databazës, çdo natë', 'fotot': 'Fotot e faturave', 'vazhdimi': 'Ndryshimet, çdo 5 minuta', 'jashte': 'Kopja jashtë serverit', 'celesat': 'Çelësat e rikthimit'};
  Widget _backups(J d) {
    final l = d.l('last');
    bool old(J x) => !x.has('goodAt') || DateTime.now().difference(DateTime.parse(x.s('goodAt'))).inHours >= (x.s('kind') == 'vazhdimi' ? 1 : 30);
    return Panel(title: 'Kopjet rezervë të serverit', child: Gap([
      if (l.isEmpty) const Note('Asnjë kopje rezervë nuk është regjistruar ende. Shihni nëse shërbimi «backup» punon në server.', bad: true),
      for (final x in l)
        Row(children: [
          Expanded(child: two(_kinds[x.s('kind')] ?? x.s('kind'), [if (x.has('goodAt')) 'E fundit e mirë ${fmtTime(x.s('goodAt'))}', if (x.s('message').isNotEmpty) x.s('message')].join('. '))),
          Pill(!x.b('ok') ? 'Dështoi' : old(x) && x.s('kind') != 'celesat' ? 'E vjetër' : 'Në rregull', x.b('ok') && (!old(x) || x.s('kind') == 'celesat') ? Tone.good : Tone.bad),
        ]),
    ]));
  }

  Future<void> restore() async {
    final d = await pickCopy();
    if (d == null || !mounted) return;
    await ask(context, 'Rikthe një market', label: 'Kodi i kopjes', secret: true, submit: 'Rikthe', text: 'Marketi krijohet në këtë server siç ishte në çastin e kopjes. Pastaj vendosini pronarit fjalëkalim të ri.', onOk: (v) async {
      final data = Spare.unpack('market', d.bytes, [Spare.codeKey(v)]);
      final r = J.of(await api.send('/admin/restore', data));
      toast('Marketi «${r.s('name')}» u rikthye.');
      q.reload();
    });
  }

  void create() {
    final name = ctl(), owner = ctl(), phone = ctl(), address = ctl(), login = ctl(), pass = ctl(tempPassword()), trial = ctl('1'), key = newId();
    modal<void>(context, 'Market i ri', (m) => FormBox(submit: 'Krijo marketin', onSave: () async {
          await api.call('/admin/businesses', body: {'name': name.text.trim(), 'phone': orNull(phone), 'address': orNull(address), 'ownerName': owner.text.trim(), 'username': login.text.trim(), 'password': pass.text, 'trialMonths': parseNum(trial.text)?.round() ?? 0}, key: key);
          toast('Marketi u krijua.');
          if (m.mounted) Navigator.pop(m);
          q.reload();
          if (mounted) handOver(login.text.trim(), pass.text);
        }, children: [
          Half(Txt('Emri i marketit', name, required: true, auto: true)), Half(Txt('Pronari', owner, required: true)), Half(Txt('Telefoni', phone)), Half(Txt('Adresa', address)), Half(Txt('Përdoruesi i pronarit', login, required: true, plain: true)),
          Half(Txt('Fjalëkalimi fillestar', pass, required: true, plain: true, min: 8, hint: 'E krijoi programi. Vlen 3 ditë; pronari zgjedh të vetin në kyçjen e parë.')), Half(Txt('Muaj prove', trial, number: true, dec: 0, most: 12)),
        ]));
  }

  void detail(J b) {
    final url = '/admin/businesses/${b.s('id')}', off = b.s('status') == 'active', months = ctl('1'), sum = ctl(), note = ctl();
    var until = b.sn('paidUntil'), key = newId();
    modal<void>(context, b.s('name'), wide: true, (m) => Fetch('$url/payments', (context, p) => Gap([
              Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [_state(b), Muted('Pronari ${b.s('ownerName')}, përdoruesi ${b.s('ownerUsername')}, telefoni ${b.sn('ownerPhone') ?? 'mungon'}, email-i ${b.sn('ownerEmail') ?? 'mungon'}, kyçja me dy hapa ${b.b('ownerTwoStep') ? 'e ndezur' : 'e fikur'}. Abonimi deri më ${fmtDate(until)}.', small: false)]),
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
              }, children: [Half(Txt('Muaj', months, number: true, required: true, dec: 0, most: 60)), Half(Txt('Shuma', sum, number: true, required: true, placeholder: '0,00')), Txt('Shënim', note)]),
              Load(p, () => Tbl<J>(p.list, [Col('Data', (x) => fmtDate(x.sn('createdAt'))), Col('Muaj', (x) => x.i('months'), right: true), Col('Vlen deri', (x) => fmtDate(x.sn('paidUntil'))), Col('Shuma', (x) => money(x.n('amount')), right: true)], empty: 'Asnjë pagesë ende.')),
              Wrap(alignment: WrapAlignment.end, spacing: 9, runSpacing: 9, children: [
                Btn('Fjalëkalim i ri për pronarin', () => resetOwner(m, b)),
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

  void resetOwner(BuildContext context, J b) {
    final pass = ctl(tempPassword());
    var drop = false;
    modal<void>(context, 'Fjalëkalim i ri për ${b.s('ownerUsername')}', (m) => Live(builder: (_, set) => FormBox(submit: 'Vendos', onSave: () async {
          await api.call('/admin/businesses/${b.s('id')}/reset-owner', body: {'password': pass.text, 'dropTwoStep': drop});
          toast('Fjalëkalimi u vendos.');
          if (m.mounted) Navigator.pop(m);
          if (mounted) handOver(b.s('ownerUsername'), pass.text);
          q.reload();
        }, children: [
          Note('Dikush mund të shtiret si pronar. Mbylleni telefonatën dhe thirreni ju në numrin e regjistruar: ${b.sn('ownerPhone') ?? 'mungon'}.', bad: true),
          Txt('Fjalëkalimi i përkohshëm (së paku 8 shenja)', pass, required: true, plain: true, min: 8, hint: 'Vlen 3 ditë. Pronari zgjedh të vetin në kyçjen e parë.'),
          if (b.b('ownerTwoStep')) Check('E ka humbur edhe telefonin: fike kyçjen me dy hapa', drop, (v) => set(() => drop = v)),
        ])));
  }

  /// Të dhënat që i jepen pronarit; pas mbylljes nuk shihen më.
  void handOver(String user, String password) => modal<void>(context, 'Jepini pronarit', (m) => Gap([
        SelectableText('Përdoruesi: $user\nFjalëkalimi: $password', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, height: 1.5)),
        const Muted('Pas mbylljes nuk shfaqet më. Vlen 3 ditë.', small: false),
        Wrap(spacing: 9, runSpacing: 9, children: [
          Btn('Kopjo', () async {
            await Clipboard.setData(ClipboardData(text: 'Përdoruesi: $user\nFjalëkalimi: $password'));
            toast('U kopjua.');
          }),
          Btn('E ruajta', () => Navigator.pop(m), kind: K.primary),
        ]),
      ]));
}

/// P.sh. «k7mp-x3dn-w9ta», pa shenja që ngatërrohen (0/o, 1/l).
String tempPassword() {
  const abc = 'abcdefghjkmnpqrstuvwxyz23456789';
  final r = Random.secure();
  return [for (var i = 0; i < 3; i++) [for (var k = 0; k < 4; k++) abc[r.nextInt(abc.length)]].join()].join('-');
}

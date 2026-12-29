import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/dates.dart';
import '../core/json.dart';
import '../core/session.dart';
import '../ui.dart';
import 'hours.dart';

class StaffPage extends StatefulWidget {
  const StaffPage({super.key});
  @override
  State<StaffPage> createState() => _StaffPageState();
}

class _StaffPageState extends State<StaffPage> with Queries {
  final manage = session.can('staff.manage'), wages = session.can('staff.pay');
  late String tab = manage ? 'u' : 'h';
  late final users = query(), roles = query(), perms = query();
  void reload() {
    users.reload();
    roles.reload();
  }

  @override
  Widget build(BuildContext context) {
    if (manage) {
      users.use('/staff');
      roles.use('/staff/roles');
      perms.use('/staff/permissions');
    }
    final ready = roles.data != null && perms.data != null;
    String names(J u) => u.s('kind') == 'owner' ? 'Pronar' : [for (final r in roles.list) if (u.ss('roleIds').contains(r.s('id'))) r.s('name'), if (u.ss('granted').isNotEmpty || u.ss('denied').isNotEmpty) 'privilegje të veçanta'].join(', ');
    return PageBody(title: 'Punëtorët', onRefresh: reload, actions: [if (tab != 'h') Btn(tab == 'u' ? 'Punëtor i ri' : 'Rol i ri', ready ? () => tab == 'u' ? user(null) : role(null) : null, icon: LucideIcons.plus, kind: K.primary)], children: [
      Seg(tab, [if (manage) ...const [('u', 'Llogaritë'), ('r', 'Rolet')], if (wages) ('h', 'Orët dhe rrogat')], (v) => setState(() => tab = v)),
      if (tab == 'h') const HoursTab()
      else if (tab == 'u')
        Load(users, () => Panel(flush: true, child: Tbl<J>(users.list, [
              Col('Emri', (u) => two(u.s('fullName'), u.s('username'))), Col('Nr.', (u) => u.s('staffNo'), w: 56, hide: true), Col('Rolet', (u) => names(u).isEmpty ? '—' : names(u)), Col('Kyçja e fundit', (u) => fmtTime(u.sn('lastLoginAt')), hide: true), Col('Statusi', (u) => Pill(u.b('active') ? 'Aktiv' : 'Joaktiv', u.b('active') ? Tone.good : Tone.bad), right: true),
            ], onRow: (u) => u.s('kind') == 'owner' || u.s('id') == session.me.s('id') ? toast('Kjo llogari nuk ndryshohet këtu.') : ready ? user(u) : null)))
      else
        Load(roles, () => Panel(flush: true, child: Tbl<J>(roles.list, [Col('Roli', (r) => r.s('name')), Col('Privilegje', (r) => r.ss('permissions').length, right: true), Col('Punëtorë', (r) => r.i('users'), right: true)], onRow: perms.data == null ? null : role))),
    ]);
  }

  Widget permList(bool Function(String) has, void Function(String, bool) toggle, [String Function(String)? mark]) => Cols(min: 250, [
        for (final MapEntry(:key, value: list) in groupBy(perms.list, (p) => p.s('group')).entries)
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(key, style: Theme.of(context).textTheme.titleSmall),
            for (final p in list) Check(p.s('label'), has(p.s('key')), session.can(p.s('key')) ? (v) => toggle(p.s('key'), v) : null, trailing: switch (mark?.call(p.s('key')) ?? '') { '' => null, final m => Pill(m, Tone.warn) }),
          ]),
      ]);

  void user(J? u) {
    final stores = session.stores, all = roles.list;
    final name = ctl(u?.s('fullName')), login = ctl(u?.s('username')), phone = ctl(u?.s('phone')), pass = ctl();
    final roleIds = {...?u?.ss('roleIds')}, storeIds = {...?u?.ss('storeIds')}, granted = {...?u?.ss('granted')}, denied = {...?u?.ss('denied')};
    var active = u?.b('active') ?? true, two = u?.b('twoStepRequired') ?? false, everywhere = u?.b('allStores') ?? stores.length == 1;
    void put(Set<String> s, String k, bool on) => on ? s.add(k) : s.remove(k);
    modal<void>(context, u?.s('fullName') ?? 'Punëtor i ri', wide: true, (m) => Live(builder: (_, set) {
          final base = {for (final r in all) if (roleIds.contains(r.s('id'))) ...r.ss('permissions')};
          return FormBox(onSave: () async {
            if (!RegExp(r'^[A-Za-z0-9._@\-]{3,60}$').hasMatch(login.text.trim())) throw const Fail('Përdoruesi: 3–60 shkronja pa ë/ç, numra ose . _ @ -');
            await api.call('/staff${u == null ? '' : '/${u.s('id')}'}', method: u == null ? 'POST' : 'PUT', body: {
              'fullName': name.text.trim(), 'username': login.text.trim(), 'phone': orNull(phone), 'password': pass.text.isEmpty ? null : pass.text, 'active': active, 'twoStepRequired': two, 'allStores': everywhere, 'storeIds': [...storeIds], 'roleIds': [...roleIds],
              'granted': [for (final k in granted) if (!base.contains(k)) k], 'denied': [for (final k in denied) if (base.contains(k)) k],
            });
            toast('U ruajt.');
            if (m.mounted) Navigator.pop(m);
            reload();
          }, children: [
            Half(Txt('Emri dhe mbiemri', name, required: true)), Half(Txt('Telefoni', phone, keyboard: TextInputType.phone)), Half(Txt('Përdoruesi', login, required: true, plain: true, hint: 'Me këtë kyçet')),
            Half(Txt(u == null ? 'Fjalëkalimi fillestar' : 'Fjalëkalim i ri', pass, plain: true, required: u == null, min: 8, hint: u == null ? 'Së paku 8 shenja. Punëtori e ndryshon në kyçjen e parë.' : 'Bosh = mbetet i njëjti')),
            const Head2('Rolet'),
            for (final r in all) Half(Check(r.s('name'), roleIds.contains(r.s('id')), (v) => set(() => put(roleIds, r.s('id'), v)))),
            if (stores.length > 1) ...[
              const Head2('Pikat e shitjes'), Check('Të gjitha', everywhere, (v) => set(() => everywhere = v)),
              if (!everywhere) for (final s in stores) Half(Check(s.s('name'), storeIds.contains(s.s('id')), (v) => set(() => put(storeIds, s.s('id'), v)))),
            ],
            const Head2('Privilegjet'), const Muted('Rolet i plotësojnë vetë. Këtu mund të shtoni ose hiqni secilin për këtë punëtor.'),
            permList((k) => (base.contains(k) || granted.contains(k)) && !denied.contains(k), (k, on) => set(() {
                  put(granted, k, on && !base.contains(k));
                  put(denied, k, !on && base.contains(k));
                }), (k) => denied.contains(k) && base.contains(k) ? 'hequr' : granted.contains(k) && !base.contains(k) ? 'shtuar' : ''),
            Check('Kërko edhe kod nga telefoni në kyçje', two, (v) => set(() => two = v)),
            const Muted('Rekomandohet për menaxherin dhe financierin, që shohin paratë. Për arkëtarin dhe depoistin nuk duhet.'),
            Check('Llogaria është aktive', active, (v) => set(() => active = v)),
          ]);
        }));
  }

  void role(J? r) {
    final name = ctl(r?.s('name')), list = {...?r?.ss('permissions')};
    modal<void>(context, r == null ? 'Rol i ri' : 'Roli ${r.s('name')}', wide: true, (m) => Live(builder: (_, set) => FormBox(onSave: () async {
          await api.call('/staff/roles${r == null ? '' : '/${r.s('id')}'}', method: r == null ? 'POST' : 'PUT', body: {'name': name.text.trim(), 'permissions': [...list]});
          toast('Roli u ruajt.');
          if (m.mounted) Navigator.pop(m);
          reload();
        }, extra: r == null ? null : Btn('Fshi rolin', () async {
          if (await ask(m, 'Fshi rolin ${r.s('name')}', text: 'Roli fshihet vetëm nëse nuk e përdor askush.', submit: 'Fshi', onOk: (_) => api.call('/staff/roles/${r.s('id')}', method: 'DELETE')) && m.mounted) {
            Navigator.pop(m);
            reload();
          }
        }, kind: K.danger), children: [Txt('Emri i rolit', name, required: true), permList(list.contains, (k, on) => set(() => on ? list.add(k) : list.remove(k)))])));
  }
}

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/dates.dart';
import '../core/fiscal.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/session.dart';
import '../ui.dart';

const _kinds = {kSale: 'Shitje', kCancel: 'Anulim', kReturn: 'Kthim'};

/// Kuponi fiskal i Kosovës: të dhënat e biznesit, regjistrimi i kësaj arke dhe kuponët që ATK-ja nuk i pranoi.
class FiscalPanel extends StatefulWidget {
  const FiscalPanel({super.key});
  @override
  State<FiscalPanel> createState() => _FiscalPanelState();
}

class _FiscalPanelState extends State<FiscalPanel> with Queries {
  late final regs = query(), list = query();
  late String mode = session.business.sn('fiscalMode') ?? 'off';
  final no = ctl(session.business.s('fiscalNo')), app = ctl(session.business.s('fiscalAppId'));
  late final branch = {for (final s in session.stores) s.s('id'): ctl(s.s('fiscalBranch'))}, city = {for (final s in session.stores) s.s('id'): ctl(s.s('city'))};

  static int? _whole(String s) => RegExp(r'^\d+$').hasMatch(s.trim()) ? int.parse(s.trim()) : null;

  @override
  Widget build(BuildContext context) {
    final now = session.business.sn('fiscalMode') ?? 'off';
    regs.use(now == 'off' ? null : '/fiscal/registers');
    list.use(now == 'off' ? null : '/fiscal/coupons${qs({'from': today(-30), 'to': today()})}');
    final d = list.row;
    return Panel(title: 'Kuponi fiskal (Kosovë)', child: Gap([
      const Note('Programi ende nuk është certifikuar nga ATK-ja. Deri atëherë përdoreni vetëm në provë dhe lëshoni kuponin fiskal me pajisjen tuaj ekzistuese.'),
      FormBox(cancel: false, onSave: () async {
        await api.call('/fiscal/settings', method: 'PUT', body: {
          'mode': mode, 'fiscalNo': orNull(no), 'appId': _whole(app.text),
          'stores': [for (final s in session.stores) {'id': s.s('id'), 'branch': _whole(branch[s.s('id')]!.text), 'city': orNull(city[s.s('id')]!)}],
        });
        await session.refresh();
        if (mounted) setState(() {});
        toast('Cilësimet u ruajtën.');
      }, children: [
        Sel('Gjendja', mode, const [('off', 'I fikur'), ('test', 'Provë (nuk vlen si kupon fiskal)'), ('live', 'I vërtetë, te ATK-ja')], (v) => setState(() => mode = v)),
        if (mode != 'off') ...[
          Half(Txt('Numri i fiskalizimit', no, plain: true, hint: 'Merret nga EDI')), Half(Txt('Application ID', app, plain: true, keyboard: TextInputType.number, hint: 'E jep ATK-ja pas certifikimit')),
          for (final s in session.stores) ...[Half(Txt('Nr. i degës: ${s.s('name')}', branch[s.s('id')]!, plain: true, keyboard: TextInputType.number, hint: '1 deri në 99')), Half(Txt('Qyteti: ${s.s('name')}', city[s.s('id')]!))],
        ],
      ]),
      if (now != 'off') ...[
        const Head2('Arkat'),
        Load(regs, () => Gap(by: 8, [
              for (final r in regs.list)
                Row(children: [
                  Expanded(child: two('${r.s('name')}, ${r.s('store')}', r.s('fiscalMode') == now && r.has('fiscalKey') ? 'Nr. ${r.i('fiscalPos')}, regjistruar më ${fmtDate(r.sn('fiscalAt'))}' : 'E paregjistruar')),
                  if (fiscal.state(session.business, r.s('id'), serverKey: r.sn('fiscalKey')) == FiscalState.ready) const Pill('Kjo pajisje', Tone.good) else Btn('Regjistro këtë pajisje', () => register(r, now), small: true),
                ]),
            ])),
        if (d != null) ...[
          Head2('Kuponët, 30 ditët e fundit'),
          PL([
            ('Të pranuar nga ATK-ja', '${d.j('totals').i('sent')}', 0), ('Presin dërgimin', '${d.j('totals').i('pending')}', 0), ('Të refuzuar', '${d.j('totals').i('failed')}', 0), ('Shitje pa kupon fiskal', '${d.i('missing')}', 0),
          ]),
          for (final c in d.l('rows').where((c) => c.s('status') == 'failed').take(20))
            Row(children: [
              Expanded(child: two('${_kinds[c.i('type')]} #${c.i('number')}, ${money(c.n('total'))}, ${fmtTime(c.sn('issuedAt'))}', c.sn('error'))),
              Btn('Ridërgo', () => api.call('/fiscal/coupons/${c.s('id')}/retry', method: 'POST').then((_) => list.reload()).catchError(fail), small: true),
            ]),
        ],
      ],
    ]));
  }

  void register(J r, String mode) {
    final pos = ctl(r.has('fiscalPos') ? '${r.i('fiscalPos')}' : '');
    var atk = mode == 'live';
    modal<void>(context, 'Regjistro «${r.s('name')}»', (m) => Live(builder: (_, set) => FormBox(submit: 'Regjistro', onSave: () async {
          final n = _whole(pos.text), nui = _whole(session.business.s('taxNumber').replaceAll(' ', ''));
          if (n == null || n < 1 || n > 99) throw const Fail('Numri i arkës duhet të jetë 1 deri në 99.');
          if (nui == null || !r.has('fiscalBranch')) throw const Fail('Plotësoni dhe ruani fillimisht NUI-n dhe numrin e degës.');
          final key = FiscalKey.create(), id = r.s('id');
          J? biz;
          if (atk) biz = J.of(await api.call('/fiscal/registers/$id/verify', body: {'pos': n}));
          final done = J.of(await api.call('/fiscal/registers/$id', method: 'PUT', body: {
            'pos': n, 'mode': mode, 'publicKey': key.public,
            if (biz != null) ...{'csr': key.csr(business: biz.s('businessName'), nui: nui, branch: r.i('fiscalBranch'), pos: n), 'businessName': biz.s('businessName'), 'verificationCode': biz.s('verificationCode')},
          }));
          fiscal.save(id, mode: mode, key: key, nui: nui, branch: r.i('fiscalBranch'), pos: n, app: int.parse(session.business.s('fiscalAppId')), city: r.s('city'), seq: r.i('lastSeq'), certificate: done.sn('certificate'));
          local.set('register:${r.s('storeId')}', id);
          toast('Arka u regjistrua në këtë pajisje.');
          if (m.mounted) Navigator.pop(m);
          regs.reload();
          await session.warm();
        }, children: [
          const Text('Regjistroni vetëm kompjuterin ku punon kjo arkë. Çelësi i nënshkrimit krijohet këtu dhe nuk del nga kjo pajisje. Nëse arka ishte e regjistruar diku tjetër, ajo pajisje nuk lëshon më kuponë.'),
          Txt('Numri i arkës (Pos ID)', pos, required: true, auto: true, plain: true, keyboard: TextInputType.number, hint: 'I ndryshëm për çdo arkë të së njëjtës degë'),
          if (mode == 'test') Check('Regjistroje edhe te serveri i provës i ATK-së', atk, (v) => set(() => atk = v)),
        ])));
  }
}

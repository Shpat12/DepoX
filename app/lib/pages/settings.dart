import 'package:barcode/barcode.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:printing/printing.dart';

import '../core/api.dart';
import '../core/dates.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/print.dart';
import '../core/session.dart';
import '../lock.dart';
import '../main.dart';
import '../ui.dart';
import 'fiscal.dart';
import 'safety.dart';

final themeMode = ValueNotifier(ThemeMode.system);

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});
  @override
  Widget build(BuildContext context) => PageBody(title: 'Cilësimet', children: [
        Cols(min: 380, [const _Device(), const _Lock(), const SafetyPanel(), const _Printers(), if (session.can('settings.manage')) ...const [_Biz(), _Places(), FiscalPanel()], const TwoStepPanel(), const PasswordPanel()]),
      ]);
}

class _Device extends StatefulWidget {
  const _Device();
  @override
  State<_Device> createState() => _DeviceState();
}

class _DeviceState extends State<_Device> with Busy {
  static final info = PackageInfo.fromPlatform();
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: offline, builder: (context, _) {
        final q = offline.of(session.businessId), store = session.store;
        return Panel(title: 'Kjo pajisje', child: Gap([
          Sel('Pamja', local.get('theme') ?? 'system', const [('system', 'Sipas pajisjes'), ('light', 'E çelët'), ('dark', 'E errët')], (v) {
            local.set('theme', v == 'system' ? null : v);
            themeMode.value = ThemeMode.values.byName(v);
          }),
          Sel('Etiketat e peshores përmbajnë', local.get('scaleMode') ?? 'weight', const [('weight', 'Peshën (gram)'), ('price', 'Çmimin (cent)')], (v) => local.set('scaleMode', v)),
          Btn('Ndërro arkën e kësaj pajisjeje', () {
            local.set('register:${store.s('id')}', null);
            toast('Arka zgjidhet përsëri kur ta hapni faqen «Arka».');
          }),
          Head2('Veprime të padërguara: ${q.length}'),
          for (final i in q)
            Row(children: [
              Expanded(child: two([i.kind == 'sale' ? 'Shitje' : i.title, if (i.total != null) money(i.total), fmtTime(i.createdAt), i.userName].join(', '), i.error)),
              if (i.error != null && i.kind != 'sale')
                Btn('Hiq', () => ask(context, 'Hiq veprimin e refuzuar', submit: 'Hiq', text: '${i.title}, ${fmtTime(i.createdAt)}.\n\nServeri nuk e pranoi: ${i.error}\n\nPas heqjes ky veprim nuk regjistrohet askund.', onOk: (_) async => offline.drop(i)), small: true, kind: K.danger),
            ]),
          if (q.isNotEmpty) Btn('Dërgo tani', () => run(() async {
                await offline.sync(session.businessId, retryFailed: true);
                final left = offline.of(session.businessId).length;
                toast(left > 0 ? '$left ende të padërguara.' : 'Të gjitha u dërguan.', bad: left > 0);
              }), busy: busy),
          FutureBuilder(future: info, builder: (_, s) => Muted('Serveri ${Uri.parse(api.base).host}, versioni ${s.data?.version ?? ''}')),
        ]));
      });
}

class _Lock extends StatefulWidget {
  const _Lock();
  @override
  State<_Lock> createState() => _LockState();
}

class _LockState extends State<_Lock> {
  final pin = ctl();
  String minutes = '${lock.minutes}';
  @override
  Widget build(BuildContext context) => Panel(title: 'PIN-i im në këtë pajisje', child: Gap([
        Text(lock.on ? 'E ndezur: ekrani kyçet pas ${lock.minutes} minutash pa punë dhe hapet me PIN-in tuaj, edhe pa internet. Kur edhe arkëtarët e tjerë e vendosin PIN-in e tyre në këtë pajisje, ndërroheni nga ekrani i kyçur pa shkruar fjalëkalimin.' : 'Kur largoheni nga pajisja, ekrani kyçet vetë dhe hapet me PIN. Kështu askush nuk e përdor llogarinë tuaj, dhe arkëtarët ndërrohen shpejt në të njëjtën arkë.'),
        FormBox(cancel: false, submit: lock.on ? 'Ndrysho PIN-in' : 'Ndiz kyçjen', extra: lock.on ? Btn('Fike', () => setState(() => lock.clear())) : null, onSave: () async {
          lock.set(pin.text, int.parse(minutes));
          pin.clear();
          setState(() {});
          toast('Kyçja e ekranit u ndez.');
        }, children: [
          Half(Txt('PIN-i i ri', pin, required: true, secret: true, max: 8, keyboard: TextInputType.number, hint: '4 deri në 8 shifra')),
          Half(Sel('Kyçet pas', minutes, [for (final m in [1, 2, 5, 10, 30]) ('$m', '$m min')], (v) => setState(() => minutes = v))),
        ]),
      ]));
}

class _Printers extends StatefulWidget {
  const _Printers();
  @override
  State<_Printers> createState() => _PrintersState();
}

class _PrintersState extends State<_Printers> with Busy {
  final ip = ctl(local.get('printerIp'));
  List<Printer> found = [];
  @override
  void initState() {
    super.initState();
    if (PrintService.desktop) {
      Printing.listPrinters().then((l) {
        if (mounted) setState(() => found = l);
      }).ignore();
    }
  }

  Widget _pick(String label, String key) {
    final now = local.get(key);
    return Sel(label, now ?? '', [('', 'Pyet çdo herë'), for (final p in found) (p.url, p.name), if (now != null && !found.any((p) => p.url == now)) (now, 'Printeri i ruajtur (nuk u gjet)')], (v) => setState(() => local.set(key, v.isEmpty ? null : v)));
  }

  @override
  Widget build(BuildContext context) {
    final net = printer.network;
    Widget flag(String label, String key) => Check(label, local.flag(key), (v) => setState(() => local.setFlag(key, v)));
    return Panel(title: 'Printeri i kuponëve', child: Gap([
      Sel('Lidhja', net ? 'net' : 'os', const [('os', 'Printer i pajisjes (USB, Bluetooth, AirPrint)'), ('net', 'Printer termik në rrjet (Ethernet/Wi-Fi)')], (v) => setState(() => local.set('printMode', v))),
      if (net) Txt('Adresa IP e printerit', ip, plain: true, placeholder: '192.168.1.50', hint: 'Printer ESC/POS, porta 9100', onChanged: (v) => local.set('printerIp', v.trim())) else if (PrintService.desktop) _pick('Printeri', 'printer'),
      Sel('Gjerësia e letrës', printer.narrow ? '58' : '80', const [('80', '80 mm'), ('58', '58 mm')], (v) => setState(() => local.set('paper', v))),
      flag('Printo kuponin automatikisht pas çdo shitjeje', 'autoPrint'),
      if (net) flag('Hap sirtarin e parave pas pagesës cash', 'drawer'),
      if (PrintService.desktop) _pick('Printeri i etiketave të raftit', 'labelPrinter'),
      Btn('Printo provën', () => run(() => printer.lines([PLine.center(session.business.s('name'), big: true), const PLine.rule(), const PLine('Shkronjat ë, ç dhe €', '1,20 €'), const PLine('TOTALI', '1,20 €', true), const PLine.rule(), const PLine.center('Prova e printerit')], 'Prova', drawer: true)), icon: LucideIcons.printer, busy: busy),
    ]));
  }
}

class _Biz extends StatefulWidget {
  const _Biz();
  @override
  State<_Biz> createState() => _BizState();
}

class _BizState extends State<_Biz> {
  final b = session.business;
  late final name = ctl(b.s('name')), tax = ctl(b.s('taxNumber')), phone = ctl(b.s('phone')), address = ctl(b.s('address')), vat = ctl(numText(b.n('defaultVat'))), exp = ctl(numText(b.n('expiryAlertDays'))), foot = ctl(b.s('receiptFooter'));
  late bool registered = b.b('vatRegistered');
  late String stock = b.sn('stockPolicy') ?? 'warn';
  @override
  Widget build(BuildContext context) => Panel(title: 'Biznesi', child: Gap([
        FormBox(cancel: false, onSave: () async {
          await api.call('/settings/business', method: 'PUT', body: {'name': name.text.trim(), 'taxNumber': tax.text.trim(), 'phone': phone.text.trim(), 'address': address.text.trim(), 'vatRegistered': registered, 'defaultVat': parseNum(vat.text), 'receiptFooter': foot.text.trim(), 'expiryAlertDays': parseNum(exp.text)?.round(), 'stockPolicy': stock});
          await session.refresh();
          toast('Cilësimet u ruajtën.');
        }, children: [
          Txt('Emri', name, required: true), Half(Txt('Nr. fiskal (NUI)', tax, plain: true)), Half(Txt('Telefoni', phone)), Txt('Adresa', address), Check('Biznesi është deklarues i TVSH-së', registered, (v) => setState(() => registered = v)),
          Half(Txt('TVSH e parazgjedhur %', vat, number: true, required: true, most: 100)), Half(Txt('Lajmëro skadencën (ditë para)', exp, number: true, required: true, dec: 0, most: 180)), Sel('Kur stoku nuk mjafton në arkë', stock, const [('warn', 'Paralajmëro arkëtarin dhe lejo'), ('block', 'Ndalo shitjen'), ('allow', 'Lejo pa pyetur')], (v) => setState(() => stock = v)),
          if (stock == 'block') const Muted('Pa internet ndalimi mbështetet te stoku i fundit i njohur: një arkë tjetër mund ta ketë shitur mallin ndërkohë.'),
          Txt('Teksti në fund të kuponit', foot),
        ]),
        if (b.sn('paidUntil') case final d?) Muted('Abonimi vlen deri më ${fmtDate(d)}.'),
      ]));
}

class _Places extends StatefulWidget {
  const _Places();
  @override
  State<_Places> createState() => _PlacesState();
}

class _PlacesState extends State<_Places> with Queries {
  late final s = query(), r = query();
  Future<void> done() async {
    s.reload();
    r.reload();
    await session.refresh();
  }

  @override
  Widget build(BuildContext context) {
    s.use('/settings/stores');
    r.use('/settings/registers');
    return Panel(flush: true, title: 'Pikat e shitjes', actions: [if (session.me.s('kind') == 'owner') Btn('Pikë e re', () => store(null), icon: LucideIcons.plus, small: true)], child: Gap([
      Load(s, () => Tbl<J>(s.list, [Col('Pika', (x) => two(x.s('name'), x.sn('address'))), Col('Statusi', (x) => Pill(x.b('active') ? 'Aktive' : 'E mbyllur', x.b('active') ? Tone.good : Tone.bad), right: true)], onRow: store)),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Head2('Arkat', [Btn('Arkë e re', s.list.isEmpty ? null : () => register(null), icon: LucideIcons.plus, small: true)])),
      Load(r, () => Tbl<J>(r.list, [Col('Arka', (x) => two(x.s('name'), x.s('store'))), Col('Statusi', (x) => Pill(x.b('active') ? 'Aktive' : 'Joaktive', x.b('active') ? Tone.good : Tone.bad), right: true)], onRow: register)),
    ]));
  }

  void store(J? x) {
    final name = ctl(x?.s('name')), address = ctl(x?.s('address')), phone = ctl(x?.s('phone'));
    var active = x?.b('active') ?? true;
    modal<void>(context, x?.s('name') ?? 'Pikë e re shitjeje', (m) => Live(builder: (_, set) => FormBox(onSave: () async {
          await api.call('/settings/stores${x == null ? '' : '/${x.s('id')}'}', method: x == null ? 'POST' : 'PUT', body: {'name': name.text.trim(), 'address': address.text.trim(), 'phone': phone.text.trim(), 'active': active});
          if (m.mounted) Navigator.pop(m);
          await done();
        }, children: [Txt('Emri', name, required: true), Half(Txt('Adresa', address)), Half(Txt('Telefoni', phone)), if (x != null) Check('Pika është aktive', active, (v) => set(() => active = v))])));
  }

  void register(J? x) {
    final name = ctl(x?.s('name')), places = [for (final p in s.list) if (p.b('active') || p.s('id') == x?.s('storeId')) (p.s('id'), p.s('name'))];
    var active = x?.b('active') ?? true, at = x?.s('storeId') ?? places.first.$1;
    modal<void>(context, x?.s('name') ?? 'Arkë e re', (m) => Live(builder: (_, set) => FormBox(onSave: () async {
          await api.call('/settings/registers${x == null ? '' : '/${x.s('id')}'}', method: x == null ? 'POST' : 'PUT', body: {'name': name.text.trim(), 'storeId': at, 'active': active});
          if (m.mounted) Navigator.pop(m);
          await done();
        }, children: [Half(Txt('Emri', name, required: true, placeholder: 'Arka 2')), Half(Sel('Pika', at, places, x == null ? (v) => at = v : null)), if (x != null) Check('Arka është aktive', active, (v) => set(() => active = v))])));
  }
}

class PasswordPanel extends StatefulWidget {
  const PasswordPanel({super.key, this.first = false});
  final bool first;
  @override
  State<PasswordPanel> createState() => _PasswordPanelState();
}

class _PasswordPanelState extends State<PasswordPanel> {
  final current = ctl(), next = ctl(), again = ctl();
  @override
  Widget build(BuildContext context) => Panel(title: widget.first ? 'Zgjidhni fjalëkalimin tuaj' : 'Fjalëkalimi im', child: FormBox(cancel: false, submit: 'Ndrysho fjalëkalimin', onSave: () async {
        if (next.text != again.text) throw const Fail('Fjalëkalimet e reja nuk përputhen.');
        await api.call('/auth/password', body: {'current': current.text, 'next': next.text});
        for (final c in [current, next, again]) {
          c.clear();
        }
        toast('Fjalëkalimi u ndryshua.');
        if (widget.first) await session.refresh();
      }, children: [Txt('Fjalëkalimi aktual', current, required: true, secret: true), Txt('Fjalëkalimi i ri', next, required: true, secret: true, min: 8), Txt('Përsërite', again, required: true, secret: true, min: 8)]));
}

/// Kyçja me dy hapa: pas fjalëkalimit kërkohet edhe një kod nga telefoni.
class TwoStepPanel extends StatefulWidget {
  const TwoStepPanel({super.key});
  @override
  State<TwoStepPanel> createState() => _TwoStepPanelState();
}

class _TwoStepPanelState extends State<TwoStepPanel> {
  final pass = ctl(), code = ctl();
  J? start;
  List<String> spare = [];
  void clean() {
    pass.clear();
    code.clear();
  }

  @override
  Widget build(BuildContext context) {
    final on = session.me.b('twoStep'), s = start;
    return Panel(title: 'Kyçja me dy hapa', child: Gap([
      if (spare.isNotEmpty) ...[
        const Text('U ndez. Shkruajini këto kode në letër: secili vlen një herë, nëse humbni telefonin. Nuk shfaqen më.'),
        SelectableText(spare.join('\n'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, height: 1.5)),
        Btn('I ruajta kodet', () => setState(() => spare = []), kind: K.primary),
      ] else if (on) ...[
        const Text('E ndezur: në çdo kyçje me fjalëkalim kërkohet edhe kodi nga telefoni.'),
        FormBox(cancel: false, submit: 'Fike', onSave: () async {
          await api.call('/auth/two-step/off', body: {'password': pass.text, 'code': code.text.trim()});
          await session.refresh();
          clean();
          setState(() {});
          toast('Kyçja me dy hapa u fik.');
        }, children: [Half(Txt('Fjalëkalimi im', pass, required: true, secret: true)), Half(Txt('Kodi', code, required: true, plain: true))]),
      ] else if (s == null) ...[
        const Text('Edhe nëse dikush e mëson fjalëkalimin tuaj, nuk hyn dot pa telefonin tuaj. Ju duhet një aplikacion kodesh, p.sh. Google Authenticator ose Microsoft Authenticator.'),
        FormBox(cancel: false, submit: 'Vazhdo', onSave: () async {
          final r = J.of(await api.call('/auth/two-step/start', body: {'password': pass.text}));
          clean();
          setState(() => start = r);
        }, children: [Txt('Fjalëkalimi im', pass, required: true, secret: true)]),
      ] else ...[
        const Text('1. Hapni aplikacionin e kodeve në telefon dhe skanoni këtë kod.'),
        Center(child: Container(color: Colors.white, padding: const EdgeInsets.all(12), child: SizedBox.square(dimension: 190, child: CustomPaint(painter: QrPainter(s.s('uri')))))),
        SelectableText('Ose shkruajeni me dorë: ${s.s('secret')}'),
        FormBox(cancel: false, submit: 'Ndize', extra: Btn('Anulo', () => setState(() => start = null)), onSave: () async {
          final r = J.of(await api.call('/auth/two-step/confirm', body: {'code': code.text.trim()}));
          await session.refresh();
          clean();
          setState(() {
            start = null;
            spare = r.ss('codes');
          });
        }, children: [Txt('2. Kodi 6-shifror që shfaqet', code, required: true, auto: true, plain: true, keyboard: TextInputType.number)]),
      ],
    ]));
  }
}

class QrPainter extends CustomPainter {
  const QrPainter(this.text);
  final String text;
  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()..color = Colors.black;
    for (final b in Barcode.qrCode().make(text, width: size.width, height: size.height)) {
      if (b is BarcodeBar && b.black) canvas.drawRect(Rect.fromLTWH(b.left, b.top, b.width + .3, b.height + .3), ink);
    }
  }

  @override
  bool shouldRepaint(QrPainter old) => old.text != text;
}

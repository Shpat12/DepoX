import 'dart:async';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:printing/printing.dart';

import '../core/api.dart';
import '../core/dates.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/logo.dart';
import '../core/print.dart';
import '../core/session.dart';
import '../core/tax.dart';
import '../files.dart';
import '../lock.dart';
import '../main.dart';
import '../theme.dart';
import '../ui.dart';
import 'fiscal.dart';
import 'pos.dart' show SumBar, sumSize;
import 'safety.dart';
import 'secure.dart';
import 'update.dart';

final themeMode = ValueNotifier(ThemeMode.system);

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});
  @override
  Widget build(BuildContext context) => PageBody(title: 'Cilësimet', children: [
        Cols(min: 380, [const _Device(), const _Lock(), const SafetyPanel(), const _Printers(), if (session.can('settings.manage')) ...const [_Biz(), _InvoiceData(), _Places(), FiscalPanel()], const TwoStepPanel(), if (session.me.s('kind') == 'owner') const EmailPanel(), const PasswordPanel()]),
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
          if (session.can('pos.sell')) const _SumPick(),
          Sel('Etiketat e peshores përmbajnë', local.get('scaleMode') ?? 'weight', const [('weight', 'Peshën (gram)'), ('price', 'Çmimin (cent)')], (v) => local.set('scaleMode', v)),
          Btn('Ndërro arkën e kësaj pajisjeje', () {
            local.set('register:${store.s('id')}', null);
            toast('Arka zgjidhet përsëri kur ta hapni faqen «Arka».');
          }),
          if (session.can('supply.manage')) Check('Lexo faturat nga foto në këtë pajisje', local.flag('ocr'), (v) => setState(() {
            local.setFlag('ocr', v);
            photoReader.forget();
          })),
          const _Lan(),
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
          if (updater.supported) ...[
            Check('Shiko çdo ditë nëse ka version të ri', updater.auto, (v) => setState(() => updater.auto = v)),
            Align(alignment: Alignment.centerLeft, child: Btn('Shiko për version të ri', () => run(() async {
                  final r = await updater.check();
                  if (r == null) return toast('Keni versionin e fundit.');
                  if (context.mounted) await updateNow(context, r);
                }), busy: busy, small: true)),
          ],
          FutureBuilder(future: info, builder: (_, s) => Muted('Serveri ${Uri.parse(api.base).host}${api.inside ? ' (rrjeti lokal)' : ''}, versioni ${s.data?.version ?? ''}')),
        ]));
      });
}

/// Pajisjet e marketit në të njëjtin rrjet: punojnë bashkë edhe kur serveri nuk arrihet.
class _Lan extends StatefulWidget {
  const _Lan();
  @override
  State<_Lan> createState() => _LanState();
}

class _LanState extends State<_Lan> {
  late final Timer timer;
  final address = ctl();
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 3), (_) => setState(() {}));
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  Future<void> add() => modal<void>(context, 'Shto pajisje me adresë', (m) => FormBox(submit: 'Shto', onSave: () async {
        final a = address.text.trim();
        if (!RegExp(r'^\d{1,3}(\.\d{1,3}){3}(:\d{4,5})?$').hasMatch(a)) throw const Fail('Shkruani adresën IP të pajisjes tjetër, p.sh. 192.168.1.20.');
        lan.manual = {...lan.manual, a}.toList();
        address.clear();
        Navigator.pop(m);
      }, children: [const Text('Përdoreni vetëm kur pajisjet nuk e gjejnë vetë njëra-tjetrën. Adresa shihet te Cilësimet e pajisjes tjetër.'), Txt('Adresa IP', address, plain: true, required: true)]));

  @override
  Widget build(BuildContext context) {
    final near = lan.near, left = lan.stranded(), owner = session.me.s('kind') == 'owner' || session.can('settings.manage');
    return Gap(by: 9, [
      const Head2('Rrjeti lokal'),
      Check('Puno bashkë me pajisjet e tjera kur nuk ka server', lan.on, (v) async {
        local.setFlag('lanOff', !v);
        v ? await lan.start(session.businessId) : await lan.stop();
        if (mounted) setState(() {});
      }),
      if (lan.on) ...[
        Muted(near.isEmpty ? 'Asnjë pajisje tjetër në këtë rrjet tani.' : 'Në rrjet: ${near.map((p) => p.name).join(', ')}.', small: false),
        for (final s in left)
          Row(children: [
            Expanded(child: two('${s.name}: ${s.jobs.length} veprime të arkës pa dërguar', s.near ? 'Pajisja është në rrjet dhe do t\'i dërgojë vetë.' : 'Pajisja nuk është në rrjet.')),
            if (!s.near && owner)
              Btn('Dërgo nga këtu', () => ask(context, 'Dërgo punën e «${s.name}»', submit: 'Dërgo', text: 'Vetëm nëse ajo pajisje është prishur ose nuk do të ndizet më. ${s.jobs.length} veprime dërgohen nga kjo pajisje, me emrin e arkëtarit që i bëri. Nëse ajo kthehet, asgjë nuk regjistrohet dy herë.', onOk: (_) async {
                    toast('${lan.adopt(s.id)} veprime u morën.');
                    await offline.sync(session.businessId);
                  }), small: true),
          ]),
        for (final a in lan.manual)
          Row(children: [Expanded(child: Muted('Adresë e shtuar: $a', small: false)), Btn('Hiq', () => setState(() => lan.manual = [...lan.manual]..remove(a)), small: true)]),
        Align(alignment: Alignment.centerLeft, child: Btn('Shto pajisje me adresë', add, small: true)),
      ],
    ]);
  }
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

/// Madhësia e shumës te arka, me pamjen e vërtetë për këtë ekran.
class _SumPick extends StatefulWidget {
  const _SumPick();
  @override
  State<_SumPick> createState() => _SumPickState();
}

class _SumPickState extends State<_SumPick> {
  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context), now = local.get('sumSize') ?? '', wide = size.width;
    final cart = context.phone ? size.width : wide > 1700 ? 460.0 : wide > 1270 ? 400.0 : 340.0;
    return Gap(by: 8, [
      Sel('Madhësia e shumës te arka', now, const [('', 'Automatike, sipas ekranit'), ('s', 'Më e vogël'), ('l', 'Më e madhe'), ('xl', 'Shumë e madhe, kur klienti është larg')], (v) => setState(() => local.set('sumSize', v.isEmpty ? null : v))),
      ClipRRect(borderRadius: BorderRadius.circular(10), child: SumBar('Totali', money(12.71), sumSize(cart, size.height, phone: context.phone, pick: now))),
    ]);
  }
}

/// Fotoja që del në krye të faturës, njësoj në të gjitha arkat e marketit.
class _LogoPick extends StatefulWidget {
  const _LogoPick();
  @override
  State<_LogoPick> createState() => _LogoPickState();
}

class _LogoPickState extends State<_LogoPick> with Busy {
  Future<void> save(Uint8List? png) async {
    png == null ? await api.call('/settings/logo', method: 'DELETE') : await api.upload('/settings/logo', 'logo.png', png);
    await session.refresh();
    await session.loadLogo();
    toast(png == null ? 'Logoja u hoq.' : 'Logoja u ruajt. Del në faturën e radhës.');
  }

  @override
  Widget build(BuildContext context) {
    final now = printer.logo(session.businessId);
    return Labeled('Logoja në faturë', Row(children: [
      Container(
        width: 104, height: 76, padding: const EdgeInsets.all(8), alignment: Alignment.center, decoration: BoxDecoration(color: Colors.white, border: Border.all(color: context.p.line), borderRadius: BorderRadius.circular(10)),
        child: now == null ? const Text('Pa logo', style: TextStyle(color: Color(0xff5b6863), fontSize: 13)) : Image.memory(now, fit: BoxFit.contain, semanticLabel: 'Logoja e faturës'),
      ),
      const SizedBox(width: 12),
      Expanded(child: Wrap(spacing: 8, runSpacing: 8, children: [
        Btn(now == null ? 'Zgjidh foton' : 'Ndërro', () => run(() async {
              final d = await pickDoc(const ['png', 'jpg', 'jpeg', 'webp']);
              if (d != null) await save(await makeLogo(d.bytes));
            }), busy: busy, small: true),
        if (now != null) Btn('Hiqe', () => run(() => save(null)), busy: busy, small: true),
      ])),
    ]), hint: 'PNG ose JPG. Në letër del bardhë e zi.');
  }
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

  void move(int by) => setState(() => local.set('paperShift', printer.shift + by == 0 ? null : '${printer.shift + by}'));

  Widget _pick(String label, String key, {String? none}) {
    final now = local.get(key);
    return Sel(label, now ?? '', [('', none ?? switch (found.where((p) => p.isDefault).firstOrNull) { final p? => 'Kryesori i kompjuterit (${p.name})', _ => 'Kryesori i kompjuterit' }), for (final p in found) (p.url, p.name), if (now != null && !found.any((p) => p.url == now)) (now, 'Printeri i ruajtur (nuk u gjet)')], (v) => setState(() => local.set(key, v.isEmpty ? null : v)));
  }

  @override
  Widget build(BuildContext context) {
    final net = printer.network;
    Widget flag(String label, String key) => Check(label, local.flag(key), (v) => setState(() => local.setFlag(key, v)));
    return Panel(title: 'Printeri i faturave', child: Gap([
      Sel('Lidhja', net ? 'net' : 'os', const [('os', 'Printer i pajisjes (USB, Bluetooth, AirPrint)'), ('net', 'Printer termik në rrjet (Ethernet/Wi-Fi)')], (v) => setState(() => local.set('printMode', v))),
      if (net) Txt('Adresa IP e printerit', ip, plain: true, placeholder: '192.168.1.50', hint: 'Printer ESC/POS, porta 9100', onChanged: (v) => local.set('printerIp', v.trim())) else if (PrintService.desktop) _pick('Printeri', 'printer'),
      Sel('Gjerësia e letrës', '${printer.paper ?? (net ? 80 : '')}', [if (!net) const ('', 'Automatike, sipas printerit'), const ('58', '58 mm'), const ('80', '80 mm')], (v) => setState(() => local.set('paper', v.isEmpty ? null : v))),
      Sel('Madhësia e tekstit', local.get('paperText') ?? '', const [('s', 'Më e vogël'), ('', 'Normale'), ('l', 'Më e madhe')], (v) => setState(() => local.set('paperText', v.isEmpty ? null : v))),
      Labeled('Zhvendos faturën majtas ose djathtas', Row(children: [
        IcoBtn(LucideIcons.minus, 'Majtas 1 mm', printer.shift <= -20 ? null : () => move(-1), boxed: true),
        Expanded(child: Text(printer.shift == 0 ? 'Në mes' : '${printer.shift.abs()} mm ${printer.shift < 0 ? 'majtas' : 'djathtas'}', textAlign: TextAlign.center)),
        IcoBtn(LucideIcons.plus, 'Djathtas 1 mm', printer.shift >= 20 ? null : () => move(1), boxed: true),
      ]), hint: net ? 'Printeri në rrjet zhvendoset vetëm djathtas.' : null),
      if (net) flag('Hap sirtarin e parave pas pagesës cash', 'drawer'),
      Wrap(spacing: 8, runSpacing: 8, children: [
        Btn('Printo provën', () => run(() => printer.trial(session.business)), icon: LucideIcons.printer, busy: busy),
        if (Platform.isWindows && !net) Btn('Cilësimet e Windows-it', () => run(printer.setup)),
      ]),
      if (!net && !PrintService.desktop) const Muted('Në telefon dritarja e printimit është e sistemit. Pa dritare printon vetëm printeri në rrjet.'),
      if (PrintService.desktop) ...[_pick('Printeri i etiketave të raftit', 'labelPrinter'), _pick('Printeri A4 për faturat e bizneseve', 'a4Printer', none: 'Nuk ka: ruhet si PDF')],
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
          Txt('Teksti në fund të faturës', foot),
        ]),
        const _LogoPick(),
        Muted('Në fund të faturës del edhe: ${kAdvert.$1}, ${kAdvert.$2}, ${kAdvert.$3}.'),
        if (b.sn('paidUntil') case final d?) Muted('Abonimi vlen deri më ${fmtDate(d)}.'),
      ]));
}

/// Çka i duhet faturës tatimore përveç emrit, NUI-t dhe adresës, që janë te «Biznesi».
class _InvoiceData extends StatefulWidget {
  const _InvoiceData();
  @override
  State<_InvoiceData> createState() => _InvoiceDataState();
}

class _InvoiceDataState extends State<_InvoiceData> {
  late final f = {for (final k in ['legalName', 'vatNumber', 'bankName', 'bankAccount', 'vatExemptNote']) k: ctl(session.business.s(k))};
  @override
  Widget build(BuildContext context) {
    final b = session.business, vat = b.b('vatRegistered'), miss = [if (nuiProblem(b.s('taxNumber')) != null) 'NUI', if (!b.has('address')) 'adresa', if (vat && !b.has('vatNumber')) 'numri i TVSH-së'];
    return Panel(title: 'Fatura tatimore', child: Gap([
      if (miss.isNotEmpty) Note('Për të lëshuar fatura mungon: ${miss.join(', ')}.'),
      FormBox(cancel: false, onSave: () async {
        final v = f['vatNumber']!.text.replaceAll(' ', '');
        if (v.isNotEmpty) if (vatProblem(v) case final e?) throw Fail('$e.');
        await api.call('/settings/invoice', method: 'PUT', body: {for (final e in f.entries) e.key: e.value.text.trim()});
        await session.refresh();
        toast('Cilësimet u ruajtën.');
        if (mounted) setState(() {});
      }, children: [
        Txt('Emri i tatimpaguesit', f['legalName']!, hint: 'Si te certifikata e biznesit, p.sh. «Market Demo SH.P.K.»'), if (vat) Txt('Nr. i TVSH-së', f['vatNumber']!, plain: true, keyboard: TextInputType.number),
        Half(Txt('Banka', f['bankName']!)), Half(Txt('Nr. i llogarisë', f['bankAccount']!, plain: true)),
        if (vat) Txt('Neni i ligjit për mallin me TVSH 0%', f['vatExemptNote']!, hint: 'E thotë kontabilisti. Bosh: «Furnizim i liruar nga TVSH-ja sipas Ligjit nr. 05/L-037»'),
      ]),
      const Muted('NUI dhe adresa merren nga «Biznesi».'),
    ]));
  }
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
        final chosen = next.text;
        for (final c in [current, next, again]) {
          c.clear();
        }
        toast('Fjalëkalimi u ndryshua.');
        if (widget.first) await session.chosen(chosen);
      }, children: [Txt('Fjalëkalimi aktual', current, required: true, secret: true), Txt('Fjalëkalimi i ri', next, required: true, secret: true, min: 8), Txt('Përsërite', again, required: true, secret: true, min: 8)]));
}

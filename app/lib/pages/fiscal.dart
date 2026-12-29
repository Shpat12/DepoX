import 'dart:convert';

import 'package:flutter/services.dart' show Uint8List, rootBundle;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/api.dart';
import '../core/coupon.dart';
import '../core/dates.dart';
import '../core/fiscal.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/session.dart';
import '../files.dart';
import '../shell.dart';
import '../theme.dart';
import '../ui.dart';
import 'pos.dart' show Line, byWeight, newId;

const _kinds = {kSale: 'Shitje', kCancel: 'Anulim', kReturn: 'Kthim'};
int? _whole(String s) => RegExp(r'^\d+$').hasMatch(s.trim()) ? int.parse(s.trim()) : null;

/// Kuponi fiskal i Kosovës: të dhënat e biznesit, regjistrimi i kësaj arke, kuponët që ATK-ja nuk i pranoi dhe eksporti për të.
class FiscalPanel extends StatefulWidget {
  const FiscalPanel({super.key});
  @override
  State<FiscalPanel> createState() => _FiscalPanelState();
}

class _FiscalPanelState extends State<FiscalPanel> with Queries {
  late final regs = query(), list = query();
  late String mode = session.business.sn('fiscalMode') ?? 'off';
  final no = ctl(session.business.s('fiscalNo')), legal = ctl(session.business.s('legalName')), vat = ctl(session.business.s('vatNumber')), app = ctl(session.business.s('fiscalAppId'));
  late final branch = {for (final s in session.stores) s.s('id'): ctl(s.s('fiscalBranch'))}, city = {for (final s in session.stores) s.s('id'): ctl(s.s('city'))};

  @override
  Widget build(BuildContext context) {
    final now = session.business.sn('fiscalMode') ?? 'off';
    regs.use(now == 'off' ? null : '/fiscal/registers');
    list.use(now == 'off' ? null : '/fiscal/coupons${qs({'from': today(-30), 'to': today()})}');
    final d = list.row, refused = d?.j('totals').i('failed') ?? 0;
    return Panel(title: 'Kuponi fiskal (Kosovë)', child: Gap([
      // Kodi i ATK-së hyn te serveri vetëm pas certifikimit.
      if (!session.business.b('fiscalCertified')) const Note('Programi ende nuk është certifikuar nga ATK-ja. Deri atëherë përdoreni vetëm në provë dhe lëshoni kuponin fiskal me pajisjen tuaj ekzistuese.'),
      FormBox(cancel: false, onSave: () async {
        final moved = session.stores.any((s) => _whole(branch[s.s('id')]!.text) != (s.nn('fiscalBranch')?.toInt()) && s.has('fiscalBranch')) && regs.list.any((r) => r.has('fiscalKey'));
        if (!await sure(context, [if (moved) 'Numri i njësisë ndryshoi. Arkat e asaj pike duhen regjistruar përsëri para se të shesin.'])) return;
        await api.call('/fiscal/settings', method: 'PUT', body: {
          'mode': mode, 'fiscalNo': orNull(no), 'legalName': orNull(legal), 'vatNumber': orNull(vat), 'appId': _whole(app.text),
          'stores': [for (final s in session.stores) {'id': s.s('id'), 'branch': _whole(branch[s.s('id')]!.text), 'city': orNull(city[s.s('id')]!)}],
        });
        await session.refresh();
        regs.reload();
        await session.warm();
        if (mounted) setState(() {});
        toast('Cilësimet u ruajtën.');
      }, children: [
        Sel('Gjendja', mode, const [('off', 'I fikur'), ('train', 'Ushtrim, pa ATK'), ('test', 'Provë me serverin e ATK-së'), ('live', 'I vërtetë, te ATK-ja')], (v) => setState(() => mode = v)),
        if (mode == 'train') const Muted('Për të provuar dhe mësuar. Kuponët dalin me «PROVË» dhe nuk i dërgohen askujt, prandaj nuk duhen numra nga ATK-ja. Stoku dhe paratë e arkës ndryshojnë si zakonisht: pas ushtrimit anulojini shitjet.'),
        if (mode == 'test') const Muted('Kuponët shkojnë te serveri i provës i ATK-së. Ai i pranon vetëm me numra të vërtetë dhe me kodin që jep portali i saj.'),
        if (mode == 'test' || mode == 'live') ...[
          Txt('Emri zyrtar i tatimpaguesit', legal, hint: 'Siç është te certifikata e biznesit'),
          Half(Txt('Numri i TVSH-së', vat, plain: true, keyboard: TextInputType.number)), Half(Txt('Numri i fiskalizimit', no, plain: true, hint: 'Merret nga EDI')),
          for (final s in session.stores) ...[Half(Txt('Numri i njësisë: ${s.s('name')}', branch[s.s('id')]!, plain: true, keyboard: TextInputType.number, hint: 'Nga regjistri, p.sh. 5130484')), Half(Txt('Qyteti: ${s.s('name')}', city[s.s('id')]!))],
          // Pas certifikimit kodi vjen nga serveri dhe vlen për të gjitha marketet.
          if (mode == 'test') Txt('Kodi i softuerit për provë (Application ID)', app, plain: true, keyboard: TextInputType.number, hint: 'E jep portali i provës së ATK-së'),
        ],
      ]),
      if (now != 'off') ...[
        const Head2('Arkat'),
        Load(regs, () => Gap(by: 8, [
              for (final r in regs.list)
                Row(children: [
                  Expanded(child: two('${r.s('name')}, ${r.s('store')}', r.s('fiscalMode') == now && r.has('fiscalKey') ? 'Nr. ${r.i('fiscalPos')}, regjistruar më ${fmtDate(r.sn('fiscalAt'))}' : 'E paregjistruar')),
                  if (fiscal.state(session.business, r.s('id'), reg: r) == FiscalState.ready) const Pill('Kjo pajisje', Tone.good) else Btn('Regjistro këtë pajisje', () => register(r, now), small: true),
                ]),
            ])),
        if (d != null) ...[
          const Head2('Kuponët, 30 ditët e fundit'),
          PL(now == 'train' ? [('Kuponë ushtrimi', '${d.j('totals').i('train')}', 0)] : [
            ('Të pranuar nga ATK-ja', '${d.j('totals').i('sent')}', 0), ('Presin dërgimin', '${d.j('totals').i('pending')}', 0), ('Të refuzuar', '$refused', 0), ('Shitje pa kupon fiskal', '${d.i('missing')}', 0),
          ]),
          if (refused > 0) Note(refused == 1 ? 'Një kupon nuk u pranua.' : '$refused kuponë nuk u pranuan.', bad: true, trailing: Btn('Shiko', () => refusedCoupons(context).then((_) => list.reload()), small: true)),
        ],
        const Head2('Për kontrollin e ATK-së'),
        const Muted('Përdoret vetëm kur e kërkon ATK-ja. Çdo nxjerrje shënohet te «Historia».'),
        Align(alignment: Alignment.centerLeft, child: Btn('Nxirr të dhënat', () => exportForm(context), icon: LucideIcons.download, small: true)),
        if (session.business.sn('fiscalDeveloper') case final n?) Muted('Softueri nr. ${session.business.s('fiscalAppId')}, zhvilluesi NUI $n'),
      ],
    ]));
  }

  void register(J r, String mode) {
    // Numri i lirë i radhës, që të mos kërkohet me mend.
    final used = {for (final x in regs.list) if (x.s('storeId') == r.s('storeId')) x.i('fiscalPos')}, free = [for (var i = 1; i < 100; i++) if (!used.contains(i)) i].firstOrNull;
    final pos = ctl(r.has('fiscalPos') ? '${r.i('fiscalPos')}' : '${free ?? ''}');
    var atk = mode == 'live';
    final train = mode == 'train';
    modal<void>(context, 'Regjistro «${r.s('name')}»', (m) => Live(builder: (_, set) => FormBox(submit: 'Regjistro', onSave: () async {
          final n = _whole(pos.text), nui = _whole(session.business.s('taxNumber').replaceAll(' ', ''));
          if (n == null || n < 1 || n > 99) throw const Fail('Numri i arkës duhet të jetë 1 deri në 99.');
          if (!train && (nui == null || !r.has('fiscalBranch'))) throw const Fail('Plotësoni dhe ruani fillimisht NUI-n dhe numrin e njësisë.');
          final key = FiscalKey.create(), id = r.s('id');
          J? biz;
          if (atk) biz = J.of(await api.call('/fiscal/registers/$id/verify', body: {'pos': n}));
          final done = J.of(await api.call('/fiscal/registers/$id', method: 'PUT', body: {
            'pos': n, 'serials': true, 'mode': mode, 'publicKey': key.public,
            if (biz != null) ...{'csr': key.csr(business: biz.s('businessName'), nui: nui!, branch: r.i('fiscalBranch'), pos: n), 'businessName': biz.s('businessName'), 'verificationCode': biz.s('verificationCode')},
          }));
          fiscal.save(id, mode: mode, key: key, nui: nui ?? 0, branch: r.i('fiscalBranch'), pos: n, app: session.business.i('fiscalAppId'), city: r.s('city'), serial: done.i('serial'), today: r.i('todayNo'), at: api.now, certificate: done.sn('certificate'));
          local.set('register:${r.s('storeId')}', id);
          toast('Arka u regjistrua në këtë pajisje.');
          if (m.mounted) Navigator.pop(m);
          regs.reload();
          await session.warm();
        }, children: [
          const Text('Regjistroni vetëm kompjuterin ku punon kjo arkë. Çelësi i nënshkrimit krijohet këtu dhe nuk del nga kjo pajisje. Nëse arka ishte e regjistruar diku tjetër, ajo pajisje nuk lëshon më kuponë.'),
          Txt('Numri i arkës (Pos ID)', pos, required: true, auto: true, plain: true, keyboard: TextInputType.number, hint: 'I ndryshëm për çdo arkë të së njëjtës njësi'),
          if (mode == 'test') Check('Regjistroje edhe te serveri i provës i ATK-së', atk, (v) => set(() => atk = v)),
        ])));
  }
}

/// Kuponët që ATK-ja nuk i pranoi: arsyeja, provoje përsëri, ose kupon i ri për të njëjtën shitje.
Future<void> refusedCoupons(BuildContext context) => modal<void>(context, 'Kuponët që ATK-ja nuk i pranoi', wide: true, (m) => Fetch('/fiscal/coupons${qs({'from': today(-400), 'to': today(), 'status': 'failed'})}', (_, l) => Load(l, () {
        final rows = l.row!.l('rows');
        Future<void> after(Future<void> Function() f) async {
          try {
            await f();
          } catch (e) {
            fail(e);
          }
          l.reload();
        }

        return Gap([
          if (rows.isEmpty) const Text('Asnjë. Të gjithë kuponët janë pranuar ose presin dërgimin.') else const Muted('Programi i provon vetë përsëri, gjithnjë e më rrallë. «Provo përsëri» dërgon të njëjtin kupon tani. «Kupon i ri» lëshon një tjetër për të njëjtën shitje, me të dhënat e tanishme të biznesit.'),
          for (final c in rows)
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              two('${_kinds[c.i('type')]} #${c.i('number')}, ${money(c.n('total'))}, ${fmtTime(c.sn('issuedAt'))}', 'Kuponi ${c.i('couponNo')}, ${c.s('register')}'),
              Text(c.s('error'), style: TextStyle(color: m.p.bad)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 8, children: [
                Btn('Provo përsëri', () => after(() async {
                      await api.call('/fiscal/coupons/${c.s('id')}/retry', method: 'POST');
                      final r = await sendCoupon(c.s('id'));
                      r.s('status') == 'failed' ? toast('ATK-ja përsëri nuk e pranoi: ${r.sn('error') ?? ''}', bad: true) : toast(r.s('status') == 'sent' ? 'Kuponi u pranua.' : 'ATK-ja nuk u arrit. Dërgohet vetë.');
                    }), small: true),
                if (c.i('type') == kSale) Btn('Kupon i ri', () => after(() async => againCoupon(J.of(await api.call('/sales/${c.s('saleId')}')))), small: true),
                Btn('Shiko shitjen', () {
                  Navigator.pop(m);
                  goTo('sales', 'one', J({'id': c.s('saleId'), 'number': c.i('number')}));
                }, small: true),
              ]),
            ]),
        ]);
      })));

/// Kupon tjetër për një shitje pa kupon të pranuar, me numër të ri; dërgohet dhe printohet menjëherë.
Future<void> againCoupon(J s) async {
  final reg = fiscal.registerIn(session.business, s.s('storeId'));
  if (reg == null) throw const Fail('Lëshojeni nga një arkë e regjistruar për kupon fiskal.');
  final code = {for (final p in J.of(local.catalog(s.s('storeId')) ?? const {}).l('products')) p.s('id'): p};
  final c = fiscal.issue(reg, kSale, items: [for (final i in s.l('items')) J({...i.m, 'category': code[i.s('productId')]?.sn('category'), 'fiscalCode': code[i.s('productId')]?.sn('fiscalCode')}..remove('vat'))], payments: s.l('payments'), operator: operatorId(), registered: session.business.b('vatRegistered'), at: api.now);
  await api.call('/fiscal/sales/${s.s('id')}/coupon', body: c);
  final r = await sendCoupon(c['id'] as String);
  if (r.s('status') == 'failed') throw Fail('ATK-ja nuk e pranoi: ${r.sn('error') ?? 'pa arsye'}');
  toast('Kuponi i ri u lëshua.');
  await printCoupon(s, J({...c, 'status': r.s('status'), 'offline': r.b('offline')}), first: true);
}

/// Kuponi i shkruar me dorë kur pajisja ishte e prishur: hyn në shitje, në stok dhe te ATK-ja, me kohën e vet.
void paperSale(BuildContext context, void Function() done) {
  final store = session.store.s('id'), catalog = local.catalog(store), register = fiscal.registerIn(session.business, store);
  if (catalog == null || register == null) return toast('Hapeni te një arkë e regjistruar për kupon fiskal.', bad: true);
  final products = J.of(catalog).l('products'), reg = J.of(catalog).l('registers').firstWhere((r) => r.s('id') == register), id = newId();
  if (!reg.has('shiftId')) return toast('Hapni fillimisht arkën «${reg.s('name')}».', bad: true);
  final no = ctl(), hour = ctl(), lines = <Line>[];
  var day = today(), method = 'cash', text = '';
  Map<String, dynamic>? coupon;
  modal<void>(context, 'Kupon nga blloku i letrës', wide: true, (m) => Live(builder: (_, set) {
        final total = lines.fold(0, (a, l) => a + l.net), s = text.trim().toLowerCase();
        return FormBox(submit: 'Regjistro ${money(euro(total))}', onSave: () async {
          final t = RegExp(r'^(\d{1,2})[:.](\d{2})$').firstMatch(hour.text.trim());
          if (t == null || int.parse(t[1]!) > 23 || int.parse(t[2]!) > 59) throw const Fail('Ora shkruhet kështu: 9:40');
          final at = DateTime.parse(day).add(Duration(hours: int.parse(t[1]!), minutes: int.parse(t[2]!)));
          if (at.isAfter(api.now)) throw const Fail('Koha e kuponit është në të ardhmen.');
          if (lines.isEmpty) throw const Fail('Shtoni artikujt e kuponit.');
          if (lines.any((l) => l.qty <= 0)) throw const Fail('Shkruani sasinë e çdo artikulli.');
          final by = {for (final p in products) p.s('id'): p}, pay = [{'method': method, 'amount': euro(total)}];
          coupon ??= fiscal.issue(register, kSale, printed: false, operator: operatorId(), registered: session.business.b('vatRegistered'), at: at, payments: J.list(pay), items: [
            for (final l in lines) J({'productId': l.id, 'name': l.name, 'qty': l.qty, 'unit': l.unit, 'unitPrice': l.price, 'discount': 0.0, 'total': euro(l.net), 'vatRate': l.vat, 'category': by[l.id]?.sn('category'), 'fiscalCode': by[l.id]?.sn('fiscalCode')}),
          ]);
          try {
            await api.call('/sales', body: {
              'id': id, 'registerId': register, 'shiftId': reg.s('shiftId'), 'soldBy': session.uid, 'soldAt': at.toUtc().toIso8601String(), 'offline': true, 'paperNo': no.text.trim(), 'fiscal': coupon, 'payments': pay,
              'items': [for (final l in lines) {'productId': l.id, 'qty': l.qty, 'unitPrice': l.price}],
            });
          } on ApiError {
            coupon = null; // u refuzua: ndryshimet e formularit duan kupon të ri
            rethrow;
          }
          final r = await sendCoupon(coupon!['id'] as String);
          toast(r.s('status') == 'failed' ? 'U regjistrua, por ATK-ja nuk e pranoi kuponin: ${r.sn('error') ?? ''}' : 'Kuponi i bllokut u regjistrua.', bad: r.s('status') == 'failed');
          if (m.mounted) Navigator.pop(m);
          done();
        }, children: [
          const Muted('Kur pajisja është prishur dhe kuponin e keni shkruar me dorë. Stoku dhe paratë e arkës rregullohen vetë.'),
          Half(Txt('Numri i kuponit në bllok', no, required: true, plain: true, auto: true)), Half(DateField('Data', day, (v) => set(() => day = v), last: today())),
          Half(Txt('Ora', hour, required: true, plain: true, placeholder: '9:40')), Half(Sel('Pagesa', method, const [('cash', 'Cash'), ('card', 'Kartelë')], (v) => set(() => method = v))),
          SearchBox('Shto artikullin', (v) => set(() => text = v)),
          if (s.isNotEmpty)
            Gap(by: 0, [
              for (final p in products.where((p) => p.s('name').toLowerCase().contains(s) || p.ss('barcodes').contains(s)).take(5))
                ListTile(dense: true, contentPadding: const EdgeInsets.symmetric(horizontal: 8), title: Text(p.s('name')), trailing: Text(money(p.n('salePrice'))), onTap: () => set(() {
                      if (!lines.any((l) => l.id == p.s('id'))) lines.add(Line(id: p.s('id'), name: p.s('name'), unit: p.s('unit'), price: p.n('salePrice'), vat: p.n('vatRate'), qty: 1));
                    })),
            ]),
          for (final (i, l) in lines.indexed)
            Row(children: [
              Expanded(child: two(l.name, money(euro(l.net)))),
              Cell('Sasia: ${l.name}', numText(l.qty), (v) => set(() {
                    final q = parseNum(v) ?? 0;
                    lines[i] = l.copy(qty: byWeight(l.unit) ? round3(q) : q.roundToDouble());
                  })),
              const SizedBox(width: 6),
              Cell('Çmimi: ${l.name}', numText(l.price), (v) => set(() => lines[i] = l.copy(price: parseNum(v) ?? 0))),
              IcoBtn(LucideIcons.trash2, 'Hiq ${l.name}', () => set(() => lines.removeAt(i))),
            ]),
        ]);
      }));
}

/* ── Eksporti për ATK-në ── */
const _states = {'sent': 'pranuar', 'pending': 'pret dërgimin', 'failed': 'refuzuar', 'replaced': 'zëvendësuar'};
const _parts = {'coupons': 'kuponet', 'waiting': 'te-paderguarat', 'log': 'veprimet'};
String _sum(double v) => v.toStringAsFixed(2).replaceAll('.', ',');

/// Kolonat dhe rreshtat e një pjese; të njëjtat te CSV dhe te PDF.
({List<String> head, List<List<String>> rows}) exportTable(String part, List<J> rows) => part == 'log'
    ? (head: ['Koha', 'Kush', 'Veprimi', 'Përshkrimi', 'Nr. në zinxhir', 'Shenja'], rows: [for (final r in rows) [fmtTime(r.sn('at')), r.s('userName'), r.s('action'), r.s('summary'), r.s('sealNo'), r.s('seal')]])
    : (
        head: ['Koha', 'Pika', 'Arka', 'Njësia', 'Pos ID', 'Nr. i kuponit', 'Nr. ditor', 'Lloji', 'Kuponi i parë', 'NUIKF', 'Totali', 'TVSH', 'Gjendja', 'Offline', 'Tentime', 'Dërguar', 'Nr. i ATK-së', 'Gabimi', 'Shitja', 'Punëtori', if (part == 'waiting') ...['Të dhënat', 'Nënshkrimi']],
        rows: [
          for (final r in rows)
            [
              fmtTime(r.sn('issuedAt')), r.s('store'), r.s('register'), r.s('branch'), r.s('pos'), r.s('couponNo'), r.s('dayNo'), _kinds[r.i('type')]!, r.i('referenceNo') == 0 ? '' : r.s('referenceNo'), r.s('verificationNo'), _sum(r.n('total')), _sum(r.n('vat')),
              r.s('mode') == 'train' ? 'ushtrim, nuk u dërgua' : _states[r.s('status')]!, r.b('offline') ? 'po' : 'jo', r.s('attempts'), r.has('sentAt') ? fmtTime(r.s('sentAt')) : '', r.s('transactionNo'), r.s('error'), r.s('sale'), r.s('operator'), if (part == 'waiting') ...[r.s('details'), r.s('signature')],
            ],
        ],
      );

/// Teksti që fillon me shenjë formule nuk ekzekutohet nga Excel-i.
String csvCell(String v) {
  if (RegExp(r'^[=+@\t\r]|^-(?![\d,.]+$)').hasMatch(v)) v = "'$v";
  return v.contains(RegExp('[;"\r\n]')) ? '"${v.replaceAll('"', '""')}"' : v;
}

String exportCsv(List<String> top, List<String> head, List<List<String>> rows) => '\ufeff${[for (final t in top) csvCell(t), '', head.map(csvCell).join(';'), for (final r in rows) r.map(csvCell).join(';')].join('\r\n')}\r\n';

Future<List<int>> exportPdf(List<String> top, List<String> head, List<List<String>> rows) async {
  final doc = pw.Document(theme: pw.ThemeData.withFont(base: pw.Font.ttf(await rootBundle.load('assets/fonts/Inter-Regular.ttf')), bold: pw.Font.ttf(await rootBundle.load('assets/fonts/Inter-Bold.ttf'))));
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4.landscape, margin: const pw.EdgeInsets.all(22), maxPages: 5000,
    footer: (c) => pw.Align(alignment: pw.Alignment.centerRight, child: pw.Text('Faqja ${c.pageNumber} nga ${c.pagesCount}', style: const pw.TextStyle(fontSize: 7))),
    build: (_) => [
      for (final t in top) pw.Text(t, style: const pw.TextStyle(fontSize: 10)),
      pw.SizedBox(height: 8),
      pw.TableHelper.fromTextArray(headers: head, data: rows, headerStyle: pw.TextStyle(fontSize: 5.6, fontWeight: pw.FontWeight.bold), cellStyle: const pw.TextStyle(fontSize: 5.4), cellPadding: const pw.EdgeInsets.all(2), border: pw.TableBorder.all(width: .3)),
    ],
  ));
  return doc.save();
}

void exportForm(BuildContext context) {
  var p = (from: '${today().substring(0, 8)}01', to: today());
  final parts = {'coupons', 'waiting', 'log'};
  Future<void> save(BuildContext m, bool pdf) async {
    if (p.from.compareTo(p.to) > 0) throw const Fail('Data e fundit është para datës së fillimit.');
    if (parts.isEmpty) throw const Fail('Zgjidhni çka nxirret.');
    for (final part in _parts.keys.where(parts.contains)) {
      final r = J.of(await api.call('/fiscal/export', body: {'part': part, 'from': p.from, 'to': p.to})), b = r.j('business'), t = exportTable(part, r.l('rows'));
      final top = ['${b.s('name')}, NUI ${b.s('taxNumber')}${b.has('vatNumber') ? ', TVSH ${b.s('vatNumber')}' : ''}', 'Periudha ${fmtDate(p.from)} deri ${fmtDate(p.to)}, nxjerrë më ${fmtTime(DateTime.now().toIso8601String())}', 'Softueri MarketetOS ${r.j('app').s('version')}${r.j('app').has('id') ? ', nr. ${r.j('app').i('id')}' : ''}${r.j('app').sn('developer') == null ? '' : ', zhvilluesi NUI ${r.j('app').s('developer')}'}'];
      // Të dhënat e nënshkruara janë shumë të gjata për letër: ato janë te CSV.
      final cut = pdf && part == 'waiting' ? 2 : pdf && part == 'log' ? 1 : 0;
      final head = t.head.sublist(0, t.head.length - cut), rows = [for (final x in t.rows) x.sublist(0, x.length - cut)];
      final name = '${_parts[part]}-${p.from}-${p.to}';
      pdf ? await saveDoc('$name.pdf', Uint8List.fromList(await exportPdf(top, head, rows))) : await saveDoc('$name.csv', utf8.encode(exportCsv(top, head, rows)));
    }
    if (m.mounted) Navigator.pop(m);
  }

  modal<void>(context, 'Të dhënat për ATK-në', (m) => Live(builder: (_, set) => FormBox(submit: 'Ruaj CSV', other: ('Ruaj PDF', () => save(m, true)), onSave: () => save(m, false), children: [
        const Text('Vetëm kur e kërkon ATK-ja. Shënohet te «Historia» kush i nxori dhe për cilën periudhë.'),
        Half(DateField('Nga', p.from, (v) => set(() => p = (from: v, to: p.to)), last: today())), Half(DateField('Deri', p.to, (v) => set(() => p = (from: p.from, to: v)), last: today())),
        for (final (k, label) in const [('coupons', 'Kuponët e periudhës'), ('waiting', 'Kuponët që ATK-ja ende nuk i ka'), ('log', 'Veprimet: hyrjet, shitjet, anulimet, ndryshimet, lidhja me ATK-në')]) Check(label, parts.contains(k), (v) => set(() => v ? parts.add(k) : parts.remove(k))),
      ])));
}

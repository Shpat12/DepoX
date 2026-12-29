// Kuponi fiskal sipas kërkesave të ATK-së, me një ATK dhe një printer të rremë: prova, e vërteta, pa internet, refuzimi, kthimi, blloku i letrës, eksporti.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:marketetos/core/coupon.dart';
import 'package:marketetos/core/dates.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/files.dart' as files;
import 'package:marketetos/lock.dart';
import 'package:marketetos/pages/paper.dart';
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';

import 'drive.dart';

/// ATK-ja: pranon, refuzon ose hesht.
class Atk {
  final got = <String>[];
  int status = 200, wait = 0;
  Future<void> open() async {
    final s = await HttpServer.bind('127.0.0.1', const int.fromEnvironment('ATK', defaultValue: 18199));
    s.listen((q) async {
      final body = jsonDecode(await utf8.decodeStream(q)) as Map, path = q.uri.path;
      if (path.endsWith('/pos/coupon')) {
        got.add(body['details'] as String);
        await Future<void>.delayed(Duration(milliseconds: wait));
        q.response.statusCode = status;
      }
      q.response.write(path.contains('verify') ? '{"business_name":"Market Demo","verification_code":"K1"}' : path.contains('signcsr') ? '{"signed_certificate":"CERT"}' : status == 200 ? '{"message":"ok","transaction_id":77}' : '{"error":"BranchId nuk ekziston"}');
      await q.response.close();
    });
  }
}

/// Printeri në rrjet: mban mend çka doli në letër.
class Printer {
  final papers = <String>[];
  DateTime last = DateTime(2000);
  late int port;
  Future<void> open() async {
    final s = await ServerSocket.bind('127.0.0.1', 0);
    port = s.port;
    s.listen((c) {
      final b = <int>[];
      c.listen(b.addAll, onDone: () {
        papers.add(String.fromCharCodes([for (final x in b) const {0x89: 0xEB, 0xD3: 0xCB, 0x87: 0xE7, 0x80: 0xC7, 0xD5: 0x20AC}[x] ?? x]));
        last = DateTime.now();
        c.destroy();
      });
    });
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('SEF', (t) async {
    final d = Drive(t), wire = Wire(), atk = Atk(), paper = Printer();
    await atk.open();
    await paper.open();
    await wire.plug();
    await d.start('127.0.0.1:${wire.port}', 'sef');
    await d.login('pronari', 'demo1234');
    await d.ready();
    local
      ..set('printMode', 'net')
      ..set('printerIp', '127.0.0.1:${paper.port}');
    bool phone() => find.byTooltip('Largo menynë').evaluate().isEmpty && find.byTooltip('Shfaq menynë').evaluate().isEmpty;
    Future<void> basket() async {
      if (phone() && find.byTooltip('Mbyll shportën').evaluate().isEmpty) await d.tap(find.textContaining('Shporta ('));
    }

    Future<void> unbasket() async {
      if (find.byTooltip('Mbyll shportën').evaluate().isNotEmpty) await d.tap(find.byTooltip('Mbyll shportën'));
    }

    Finder panel(String title, String button) => find.descendant(of: find.byWidgetPredicate((w) => w is Panel && w.title == title), matching: find.widgetWithText(Btn, button));
    var pressed = DateTime.now();
    int waited() => paper.last.difference(pressed).inMilliseconds;
    Future<void> sell(List<String> codes, {bool print = true}) async {
      await unbasket();
      for (final c in codes) {
        await d.scan(c);
      }
      await basket();
      // Me para në dorë kuponi del gjithmonë në letër; pa letër vetëm me kartelë, kur klienti pajtohet.
      await d.press(print ? 'Cash' : 'Kartelë');
      if (print) expect(find.widgetWithText(Btn, 'Përfundo'), findsNothing);
      pressed = DateTime.now();
      await d.press(print ? 'Përfundo + kuponi (Enter)' : 'U pagua, kuponi në ekran');
      if (!print) {
        await d.wait(find.byType(Paper), s: 12);
        await d.shut();
      }
      await d.wait(find.byType(Dialog), gone: true, s: 12);
      await basket(); // në telefon përgjigjja shihet te shporta
    }

    Future<String> next(Future<void> Function() f, {int papers = 1}) async {
      final n = paper.papers.length;
      await f();
      await d.until(() => paper.papers.length >= n + papers, 'Nuk u printua asgjë', s: 12);
      return paper.papers.last;
    }

    Future<J> last() async => J.of(await api.call('/sales/${J.of(await api.call('/sales')).l('rows').first.s('id')}'));
    Future<J> state() async => J.of(await api.call('/fiscal/waiting?storeId=${session.store.s('id')}'));
    const coca = '5449000000439', milk = '3830001000011';

    /* ── Të dhënat dhe regjistrimi ── */
    await d.go('settings');
    await d.type('Nr. fiskal (NUI)', '810000000');
    await d.tap(panel('Biznesi', 'Ruaj'));
    await d.said('Cilësimet u ruajtën.');
    await d.choose('Gjendja', 'Provë (nuk vlen si kupon fiskal)');
    await d.type('Emri zyrtar i tatimpaguesit', 'Market Demo SH.P.K.');
    await d.type('Numri i TVSH-së', '330000000');
    await d.type('Numri i fiskalizimit', 'F-1');
    await d.type('Numri i njësisë: ${session.store.s('name')}', '5130484');
    await d.type('Qyteti: ${session.store.s('name')}', 'Prishtinë');
    await d.type('Kodi i softuerit për provë (Application ID)', '1234');
    await d.tap(panel('Kuponi fiskal (Kosovë)', 'Ruaj'));
    await d.press('Regjistro këtë pajisje');
    await d.type('Numri i arkës (Pos ID)', '1');
    await d.press('Regjistro');
    await d.see(find.textContaining('Nr. 1, regjistruar'));
    await d.shot('1-cilesimet');
    d.step('të dhënat e reja dhe numri i njësisë me 7 shifra');

    /* ── Së pari ATK-ja, pastaj printeri ── */
    await d.go('pos');
    atk.wait = 700;
    var p = await next(() => sell([coca, milk, coca]));
    expect(atk.got.length, 1);
    for (final x in ['PROV', 'TATIMPAGUESI: MARKET DEMO SH.P.K.', '5130484-810000000-1', '1000000001', 'DITOR NR. 0001', '2 X 1.70', '3.40 E', 'ARTIKUJ - 2', 'VENDI: PRISHTINË']) {
      expect(p, contains(x));
    }
    expect(p, isNot(contains('OFFLINE')));
    expect(p, isNot(contains('KOPJE')));
    await d.wait(find.text('Kuponi u pranua nga ATK-ja'));
    await d.shot('2-u-pranua');
    await d.press('Shfaq kuponin me QR');
    await d.wait(find.byType(Paper));
    await d.shot('3-kuponi-ne-ekran');
    await d.shut();
    expect(await next(() => d.press('Printo kopje')), contains('KOPJE E KUPONIT'));
    atk.wait = 0;
    final letters = paper.papers.length;
    await sell([coca], print: false);
    await d.wait(find.text('Kuponi u pranua nga ATK-ja'));
    expect(paper.papers.length, letters, reason: 'në ekran, pa letër');
    await unbasket();
    await d.scan(coca);
    await basket();
    await d.press('Me borxh');
    await d.wait(d.button('Përfundo + kuponi (Enter)'));
    expect(find.widgetWithText(Btn, 'Përfundo'), findsNothing);
    await d.press('Anulo');
    await d.tap(find.byTooltip('Zbraz shportën'));
    if (find.widgetWithText(Btn, 'Zbraz').evaluate().isNotEmpty) await d.press('Zbraz');
    await d.go('sales');
    await d.tap(find.text('#${(await last()).i('number')}'));
    expect(await next(() => d.press('Printo kuponin')), isNot(contains('KOPJE')));
    await d.wait(find.text('Printo kopje'));
    expect(await next(() => d.press('Printo kopje')), contains('KOPJE E KUPONIT'));
    expect((await last()).l('coupons').single.b('printed'), true);
    await d.shut();
    await d.go('pos');
    d.step('kuponi printohet pas përgjigjes; herën e dytë është kopje; pamja me QR');

    /* ── ATK-ja hesht, pastaj bie edhe serveri ── */
    atk.wait = 9000;
    p = await next(() => sell([milk]));
    expect(p, contains('OFFLINE'));
    expect(waited(), inInclusiveRange(4500, 8000));
    await d.wait(find.textContaining('OFFLINE. Kuponët ruhen'));
    await d.wait(find.text('Kuponi: OFFLINE, dërgohet vetë'));
    await d.shot('4-offline');
    expect(await next(() => sell([milk])), contains('OFFLINE'));
    expect(waited(), lessThan(3000), reason: 'klienti i dytë nuk e pret ATK-në');
    atk.wait = 0;
    await d.wait(find.textContaining('OFFLINE. Kuponët ruhen'), gone: true, s: 60);
    await wire.cut();
    p = await next(() => sell([coca]));
    expect(p, contains('OFFLINE'));
    await unbasket();
    expect(find.textContaining('OFFLINE. Kuponët ruhen'), findsOneWidget, reason: 'njoftimi shihet edhe pa e hapur shportën');
    await basket();
    expect(couponsHere(), 1);
    await d.wait(find.textContaining('Presin 1.'));
    await wire.plug();
    await d.until(() => couponsHere() == 0 && api.online.value, 'Radha nuk u dërgua', s: 40);
    final end = DateTime.now().add(const Duration(seconds: 40));
    while ((await state()).i('waiting') > 0) {
      expect(DateTime.now().isBefore(end), true);
      await d.tick(1000);
    }
    expect((await last()).l('coupons').single.b('offline'), true);
    d.step('ATK-ja hesht dhe serveri bie: «OFFLINE» në letër e në ekran, pastaj dërgohen vetë');

    /* ── I refuzuari ── */
    atk.status = 400;
    final before = paper.papers.length;
    await sell([milk]);
    await d.said('ATK-ja nuk e pranoi kuponin: ATK 400: BranchId nuk ekziston');
    await d.wait(find.text('Provo përsëri'));
    expect(paper.papers.length, before, reason: 'i refuzuari nuk printohet');
    await d.shot('5-refuzimi');
    await d.press('Shiko');
    await d.wait(find.text('Kupon i ri'));
    await d.shot('6-te-refuzuarit');
    await d.press('Provo përsëri');
    await d.said('ATK-ja përsëri nuk e pranoi');
    atk.status = 200;
    p = await next(() => d.press('Kupon i ri'));
    expect(p, allOf(contains('1000000007'), isNot(contains('KOPJE'))));
    await d.wait(find.textContaining('Asnjë. Të gjithë'));
    await d.shut();
    expect((await state()).i('refused'), 0);
    d.step('i refuzuari nuk printohet, arsyeja shihet, kuponi i ri pranohet');

    /* ── Kthimi dhe anulimi ── */
    await d.go('sales');
    var s = await last();
    Future<void> openLast() async => d.tap(find.text('#${s.i('number')}'));
    await sellAndBack(d, sell, [milk, coca]);
    s = await last();
    await openLast();
    await d.press('Kthim malli');
    await d.press('Krejt');
    await d.type('Arsyeja', 'e prishur');
    await d.shot('7-kthimi');
    p = await next(() => d.tap(find.byWidgetPredicate((w) => w is Btn && w.label.startsWith('Kthe '))));
    for (final x in ['KUPON FISKAL KTHIMI', 'KTHIMI I ARTIKUJVE', 'TOTALI I MBETUR', 'NR. ${s.l('coupons').single.i('no')}', 'ARTIKUJ TË KTHYER - 1']) {
      expect(p, contains(x));
    }
    await d.see(find.byTooltip('Printo kuponin e kthimit'));
    expect(await next(() => d.tap(find.byTooltip('Printo kuponin e kthimit'))), allOf(contains('KOPJE E KUPONIT'), contains('KTHIMI I ARTIKUJVE')));
    await d.shut();
    await sellAndBack(d, sell, [coca]);
    s = await last();
    await openLast();
    await d.press('Anulo shitjen');
    await d.type('Arsyeja', 'gabim në pagesë');
    p = await next(() => d.tap(find.widgetWithText(Btn, 'Anulo shitjen').last));
    expect(p, allOf(contains('KUPON FISKAL I ANULUAR'), contains('ARSYEJA E ANULIMIT: GABIM NË PAGESË')));
    await d.press('Printo anulimin');
    await d.shut();
    expect((await state()).i('refused') + (await state()).i('waiting'), 0);
    d.step('kthimi dhe anulimi printohen me kuponin e parë dhe arsyen');

    /* ── Blloku i letrës ── */
    await d.go('pos'); // lista kthehet në fillim
    await d.go('sales');
    await d.press('Kupon nga blloku i letrës');
    await d.type('Numri i kuponit në bllok', '000145');
    await d.type('Ora', '25:00');
    await d.type('Shto artikullin', 'qumësht');
    await d.tap(find.descendant(of: find.byType(ListTile), matching: find.textContaining('Qumësht')));
    await d.tap(find.byWidgetPredicate((w) => w is Btn && w.label.startsWith('Regjistro ')));
    await d.said('Ora shkruhet kështu');
    await d.type('Ora', '0:01');
    await d.shot('8-blloku');
    await d.tap(find.byWidgetPredicate((w) => w is Btn && w.label.startsWith('Regjistro ')));
    await d.said('Kuponi i bllokut u regjistrua.');
    final block = J.list(J.of(await api.call('/sales')).m['rows']).firstWhere((r) => fmtClock(r.s('soldAt')) == '00:01');
    expect(J.of(await api.call('/sales/${block.s('id')}')).s('paperNo'), '000145');
    d.step('kuponi nga blloku i letrës, me orën e vet');

    /* ── Eksporti dhe historia ── */
    final saved = <String, List<int>>{}, version = (await PackageInfo.fromPlatform()).version;
    files.saveDoc = (n, b) async => saved[n] = b;
    await d.go('settings');
    await d.press('Nxirr të dhënat');
    await d.shot('9-eksporti');
    await d.press('Ruaj CSV');
    await d.wait(find.byType(Dialog), gone: true, s: 15);
    expect(saved.length, 3);
    final csv = utf8.decode(saved.entries.firstWhere((e) => e.key.startsWith('kuponet')).value);
    for (final x in ['Market Demo SH.P.K., NUI 810000000, TVSH 330000000', 'Softueri MarketetOS $version', '1000000001', 'pranuar', 'zëvendësuar', 'Kthim', 'Anulim', '5130484']) {
      expect(csv, contains(x));
    }
    await d.press('Nxirr të dhënat');
    await d.press('Ruaj PDF');
    await d.wait(find.byType(Dialog), gone: true, s: 25);
    expect(saved.keys.where((k) => k.endsWith('.pdf')).length, 3);
    if (shots.isNotEmpty) {
      for (final e in saved.entries) {
        File('$shots/${e.key}').writeAsBytesSync(e.value);
      }
      File('$shots/letra.txt').writeAsStringSync(paper.papers.join('\n=====\n'));
    }
    await d.go('audit');
    await d.wait(find.textContaining('Nxori të dhënat për ATK-në'));
    final versions = J.list(await api.call('/audit${qs({'type': 'system', 'from': today(), 'to': today()})}')).map((r) => r.s('summary')).join('\n');
    expect(versions, contains('Programi i serverit: versioni $version, shenja '));
    await d.press('Kontrollo historinë');
    await d.said('të gjithë në rregull');
    await d.shot('10-historia');
    await d.shut();
    d.step('eksporti CSV dhe PDF, i shënuar te historia; historia e paprekur');

    /* ── I vërteti: asnjë shitje pa kupon ── */
    await d.go('settings');
    expect(find.textContaining('enkriptimin'), findsWidgets);
    await d.choose('Gjendja', 'I vërtetë, te ATK-ja');
    await d.tap(panel('Kuponi fiskal (Kosovë)', 'Ruaj'));
    await d.said('Cilësimet u ruajtën.');
    await d.see(find.textContaining('enkriptimi të mbetet gjithmonë i ndezur'));
    expect(find.widgetWithText(Btn, 'Fik enkriptimin'), findsNothing);
    await d.go('pos');
    await unbasket();
    await d.scan(coca);
    await basket();
    await d.wait(find.textContaining('prandaj nuk mund të shesë'));
    await d.shot('11-pa-regjistrim');
    expect(t.widget<Btn>(find.widgetWithText(Btn, 'Cash')).onTap, isNull);
    await d.go('settings');
    await d.press('Regjistro këtë pajisje');
    await d.press('Regjistro');
    await d.see(find.text('Kjo pajisje'));
    await d.go('pos');
    p = await next(() => sell(const []));
    expect(p, allOf(contains('KUPON FISKAL'), isNot(contains('PROV')), isNot(contains('nuk është kupon')), contains('2000000001')));
    d.step('i vërteti: pa regjistrim nuk shitet, pastaj kuponi del pa «PROVË»; enkriptimi mbetet i ndezur');

    /* ── Arkëtari ── */
    await unbasket();
    lock.set('4826', 10);
    session.another();
    await d.login('arketari', 'demo1234');
    await d.entered();
    await d.ready();
    await d.go('pos');
    atk.status = 400;
    await sell([milk]);
    await d.wait(find.textContaining('Tregojani pronarit'));
    expect(find.widgetWithText(Btn, 'Shiko'), findsNothing);
    atk.status = 200;
    p = await next(() => d.press('Provo përsëri'));
    expect(p, allOf(contains('EMRI I PUNËTORIT: ARTA'), isNot(contains('KOPJE'))));
    expect((await state()).i('refused'), 0);
    await d.go('sales');
    expect(find.text('Kupon nga blloku i letrës'), findsNothing);
    lock.set('7391', 10);
    lock.now();
    await d.tick(500);
    lock.unlock('4826', session.users.keys.firstWhere((k) => k != session.uid));
    await d.entered('Pronari');
    await d.go('audit');
    await d.wait(find.textContaining('Hyri me PIN te pajisja'));
    await d.shot('12-hyrja-me-pin');
    d.step('arkëtari: refuzimi pa butonat e pronarit; hyrja me PIN te historia');
  }, timeout: const Timeout(Duration(minutes: 9)));
}

/// Shet te arka dhe kthehet te lista e shitjeve.
Future<void> sellAndBack(Drive d, Future<void> Function(List<String>, {bool print}) sell, List<String> codes) async {
  await d.go('pos');
  await sell(codes, print: false);
  await d.go('sales');
}

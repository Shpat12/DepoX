// «Ushtrim, pa ATK»: pa asnjë numër nga ATK-ja, asgjë nuk del jashtë, letra thotë «PROVË»; dalja nga ushtrimi nuk e bllokon shitjen e vjetër.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/session.dart';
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
  testWidgets('ushtrimi', (t) async {
    final d = Drive(t), wire = Wire(), atk = Atk(), paper = Printer();
    await atk.open();
    await paper.open();
    await wire.plug();
    await d.start('127.0.0.1:${wire.port}', 'ushtrimi');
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
    Future<void> sell(List<String> codes, {bool print = true}) async {
      await unbasket();
      for (final c in codes) {
        await d.scan(c);
      }
      await basket();
      // Me para në dorë kuponi del gjithmonë në letër; pa letër vetëm me kartelë, kur klienti pajtohet.
      await d.press(print ? 'Cash' : 'Kartelë');
      if (print) expect(find.widgetWithText(Btn, 'Përfundo'), findsNothing);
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
    const coca = '5449000000439';


    Future<void> setMode(String name) async {
      await d.go('settings');
      await d.choose('Gjendja', name);
      await d.tap(panel('Kuponi fiskal (Kosovë)', 'Ruaj'));
      await d.said('Cilësimet u ruajtën.');
    }

    /* ── Ndezja: pa numra, pa shenjën e ATK-së ── */
    await d.go('settings');
    await d.type('Nr. fiskal (NUI)', '');
    await d.tap(panel('Biznesi', 'Ruaj'));
    await d.said('Cilësimet u ruajtën.');
    await setMode('Ushtrim, pa ATK');
    expect(find.byWidgetPredicate((w) => w is Txt && (w.label.startsWith('Numri i') || w.label.startsWith('Kodi i'))), findsNothing);
    await d.see(find.textContaining('nuk i dërgohen askujt'));
    await d.press('Regjistro këtë pajisje');
    expect(find.textContaining('Regjistroje edhe te serveri'), findsNothing);
    await d.type('Numri i arkës (Pos ID)', '0');
    await d.press('Regjistro');
    await d.said('Numri i arkës duhet të jetë 1 deri në 99.');
    await d.type('Numri i arkës (Pos ID)', '1');
    await d.press('Regjistro');
    await d.see(find.textContaining('Nr. 1, regjistruar'));
    await d.shot('u1-cilesimet');
    d.step('ndizet dhe regjistrohet pa asnjë numër nga ATK-ja');

    /* ── Shitja, me ATK-në që do të refuzonte ── */
    atk.status = 400;
    await d.go('pos');
    await d.wait(find.textContaining('USHTRIM. Kuponët nuk vlejnë'));
    var p = await next(() => sell([coca]));
    expect(p, allOf(contains('PROV'), contains('Ky dokument nuk'), isNot(contains('OFFLINE')), isNot(contains('NF-NUI'))));
    await d.wait(find.text('Kupon ushtrimi, nuk shkoi te ATK-ja'));
    await d.shot('u2-arka');
    await sell([coca], print: false);
    await wire.cut();
    await next(() => sell([coca]));
    expect(find.textContaining('OFFLINE. Kuponët ruhen'), findsNothing);
    await wire.plug();
    await d.until(() => offline.of(session.businessId).isEmpty && api.online.value, 'Radha nuk u dërgua', s: 40);
    d.step('kuponi del me «PROVË», edhe pa server; asnjë refuzim');

    /* ── Anulimi dhe kthimi gjatë ushtrimit ── */
    await d.go('sales');
    await d.tap(find.text('#${(await last()).i('number')}'));
    await d.press('Anulo shitjen');
    await d.type('Arsyeja', 'ushtrim');
    p = await next(() => d.tap(find.widgetWithText(Btn, 'Anulo shitjen').last));
    expect(p, allOf(contains('KUPON FISKAL I ANULUAR'), contains('PROV')));
    await d.shut();
    await d.go('pos');
    await next(() => sell([coca]));
    await d.go('sales');
    await d.tap(find.text('#${(await last()).i('number')}'));
    await d.press('Kthim malli');
    await d.press('Krejt');
    await d.type('Arsyeja', 'ushtrim');
    p = await next(() => d.tap(find.byWidgetPredicate((w) => w is Btn && w.label.startsWith('Kthe '))));
    expect(p, allOf(contains('KUPON FISKAL KTHIMI'), contains('PROV')));
    await d.shut();
    await d.go('settings');
    await d.see(find.text('Kuponë ushtrimi'));
    expect(find.text('Të pranuar nga ATK-ja'), findsNothing);
    d.step('anulimi dhe kthimi, me letrat e tyre');

    /* ── Arkëtari e sheh që është ushtrim ── */
    await d.go('pos');
    await next(() => sell([coca]));
    final open = await last();
    await d.tap(find.byTooltip('Dil'));
    await d.login('arketari', 'demo1234');
    await d.ready();
    await d.go('pos');
    await d.wait(find.textContaining('USHTRIM. Kuponët nuk vlejnë'));
    await d.shot('u3-arketari');
    await d.tap(find.byTooltip('Dil'));
    await d.login('pronari', 'demo1234');
    await d.ready();
    d.step('arkëtari e sheh shiritin «USHTRIM»');

    /* ── Dalja: shitja e ushtrimit anulohet pa kupon ── */
    await setMode('I fikur');
    await d.go('pos');
    await d.wait(find.byTooltip('Dil'));
    expect(find.textContaining('USHTRIM.'), findsNothing);
    await d.go('sales');
    await d.tap(find.text('#${open.i('number')}'));
    await d.press('Anulo shitjen');
    await d.type('Arsyeja', 'mbaroi ushtrimi');
    await d.tap(find.widgetWithText(Btn, 'Anulo shitjen').last);
    await d.until(() => find.widgetWithText(Btn, 'Anulo shitjen').evaluate().isEmpty, 'Anulimi nuk u krye');
    expect(J.of(await api.call('/sales/${open.s('id')}')).s('status'), 'voided');
    expect(atk.got, isEmpty, reason: 'asgjë nuk shkoi te ATK-ja');
    d.step('pas ushtrimit anulohet lirshëm; ATK-ja nuk mori asgjë');
  });
}

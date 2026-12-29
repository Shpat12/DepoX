// Printeri me probleme gjatë kuponit fiskal: pa letër, kapaku, i fikur; origjinali del një herë e vetme. Edhe butonat e rrallë të kuponit.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';

import 'drive.dart';
import 'sef_test.dart' show Atk;

/// Printer që përgjigjet për gjendjen e tij (DLE EOT) dhe mban mend letrat.
class Smart {
  final papers = <String>[];
  List<int> status = const [0x12, 0x12];
  late ServerSocket s;
  Future<int> open([int port = 0]) async {
    s = await ServerSocket.bind('127.0.0.1', port);
    s.listen((c) {
      final b = <int>[];
      c.listen((x) {
        if (x.length >= 6 && x[0] == 0x10 && x[1] == 4) {
          c.add(status);
          x = x.sublist(6);
        }
        b.addAll(x);
      }, onError: (_) {}, onDone: () {
        if (b.isNotEmpty) papers.add(String.fromCharCodes(b));
        c.destroy();
      });
    });
    return s.port;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('printeri', (t) async {
    final d = Drive(t), wire = Wire(), atk = Atk(), paper = Smart();
    await atk.open();
    final port = await paper.open();
    await wire.plug();
    await d.start('127.0.0.1:${wire.port}', 'printeri');
    await d.login('pronari', 'demo1234');
    await d.ready();
    local
      ..set('printMode', 'net')
      ..set('printerIp', '127.0.0.1:$port');
    Finder panel(String title, String button) => find.descendant(of: find.byWidgetPredicate((w) => w is Panel && w.title == title), matching: find.widgetWithText(Btn, button));
    Future<J> last() async => J.of(await api.call('/sales/${J.of(await api.call('/sales')).l('rows').first.s('id')}'));
    bool phone() => find.byTooltip('Largo menynë').evaluate().isEmpty && find.byTooltip('Shfaq menynë').evaluate().isEmpty;
    Future<void> unbasket() async {
      if (find.byTooltip('Mbyll shportën').evaluate().isNotEmpty) await d.tap(find.byTooltip('Mbyll shportën'));
    }

    Future<void> basket() async {
      if (phone() && find.byTooltip('Mbyll shportën').evaluate().isEmpty) await d.tap(find.textContaining('Shporta ('));
    }

    Future<void> sell([String? says]) async {
      await unbasket();
      await d.scan('5449000000439');
      await basket();
      await d.press('Cash');
      await d.press('Përfundo + kuponi (Enter)');
      await d.wait(find.byType(Dialog), gone: true, s: 12);
      if (says != null) await d.said(says);
      await basket(); // në telefon përgjigjja shihet te shporta
    }

    Future<void> printed(int n) => d.until(() => paper.papers.length == n, 'Pritej letra $n, dolën ${paper.papers.length}', s: 12);

    /* ── Printeri te Cilësimet ── */
    await d.go('settings');
    await d.choose('Gjerësia e letrës', '58 mm');
    await d.choose('Madhësia e tekstit', 'Më e madhe');
    await d.press('Printo provën');
    await printed(1);
    paper.status = const [0x12, 0x72];
    await d.press('Printo provën');
    await d.said('Printerit i ka mbaruar letra');
    paper.status = const [0x16, 0x12];
    await d.press('Printo provën');
    await d.said('Kapaku i printerit është i hapur');
    paper.status = const [0x12, 0x12];
    d.step('prova e printerit: pa letër, kapaku i hapur');

    await d.type('Nr. fiskal (NUI)', '810000000');
    await d.tap(panel('Biznesi', 'Ruaj'));
    await d.said('Cilësimet u ruajtën.');
    await d.choose('Gjendja', 'Provë (nuk vlen si kupon fiskal)');
    await d.type('Emri zyrtar i tatimpaguesit', 'Market Demo SH.P.K.');
    await d.type('Numri i fiskalizimit', 'F-1');
    await d.type('Numri i njësisë: ${session.store.s('name')}', '5130484');
    await d.type('Qyteti: ${session.store.s('name')}', 'Prishtinë');
    await d.type('Kodi i softuerit për provë (Application ID)', '1234');
    await d.tap(panel('Kuponi fiskal (Kosovë)', 'Ruaj'));
    await d.press('Regjistro këtë pajisje');
    await d.type('Numri i arkës (Pos ID)', '1');
    await d.check('Regjistroje edhe te serveri i provës i ATK-së');
    await d.press('Regjistro');
    await d.see(find.textContaining('Nr. 1, regjistruar'));
    await d.go('products');
    await d.press('Kategoritë');
    await d.tap(find.widgetWithText(Btn, 'Ndrysho').first);
    await d.choose('Kategoria te kuponi fiskal', 'Artikuj ushqimorë (AU)');
    await d.tap(find.widgetWithText(Btn, 'Ruaj').last);
    await d.tick(700);
    await d.shut();
    d.step('regjistrimi te serveri i provës, kategoria me dorë');

    /* ── Pa letër gjatë shitjes ── */
    await d.go('pos');
    paper.status = const [0x12, 0x72];
    await sell('Printerit i ka mbaruar letra');
    await printed(1);
    await d.wait(find.textContaining('Klienti duhet ta marrë në letër'));
    paper.status = const [0x12, 0x12];
    await d.press('Printo kuponin');
    await printed(2);
    await d.wait(find.textContaining('Klienti duhet ta marrë në letër'), gone: true);
    expect(paper.papers.last, allOf(contains('KUPON FISKAL'), isNot(contains('KOPJE'))));
    await d.press('Printo kopje');
    await printed(3);
    expect(paper.papers.last, contains('KOPJE E KUPONIT'));
    // I njëjti rast, por arkëtari e gjen më vonë te «Shitjet»: ende origjinali.
    await paper.s.close();
    await sell('Printeri nuk u përgjigj');
    await d.until(() => api.online.value && !offline.waiting(session.businessId), 'Radha nuk u dërgua');
    await d.tick(800);
    expect((await last()).l('coupons').single.b('printed'), isFalse);
    await paper.open(port);
    await unbasket();
    await d.go('sales');
    final number = (await last()).i('number');
    await d.tap(find.text('#$number'));
    await d.press('Printo kuponin');
    await printed(4);
    expect(paper.papers.last, isNot(contains('KOPJE')));
    await d.wait(find.text('Printo kopje'));
    await d.shut();
    // Pa server lista e ruajtur nuk e di ende; pajisja e di.
    await wire.cut();
    await d.tap(find.text('#$number'));
    await d.press('Printo kopje');
    await printed(5);
    expect(paper.papers.last, contains('KOPJE E KUPONIT'));
    await d.shut();
    await wire.plug();
    await d.until(() => api.online.value, 'Serveri nuk u kthye', s: 30);
    d.step('pa letër dhe i fikur: origjinali del një herë, pastaj vetëm kopje');

    /* ── Pa internet dhe pa printer njëherësh ── */
    await d.go('pos');
    await wire.cut();
    await paper.s.close();
    await sell('Printeri nuk u përgjigj');
    await wire.plug();
    await d.until(() => api.online.value && !offline.waiting(session.businessId), 'Radha nuk u dërgua', s: 40);
    await d.tick(500);
    final both = (await last()).l('coupons').single;
    expect((both.b('offline'), both.b('printed')), (true, false));
    await paper.open(port);
    d.step('pa internet dhe pa printer: shitja dhe kuponi ruhen, origjinali mbetet për t’u printuar');

    /* ── I refuzuari nga «Shitjet» ── */
    atk.status = 400;
    await sell('ATK-ja nuk e pranoi kuponin');
    await d.press('Shiko');
    await d.press('Shiko shitjen');
    await d.wait(find.widgetWithText(Btn, 'Lësho kupon të ri'));
    atk.status = 200;
    final n = paper.papers.length;
    await d.press('Lësho kupon të ri');
    await printed(n + 1);
    await d.wait(find.widgetWithText(Btn, 'Lësho kupon të ri'), gone: true);
    await d.shut();
    d.step('«Shiko shitjen» dhe «Lësho kupon të ri»');
  }, timeout: const Timeout(Duration(minutes: 8)));
}

// Kalim i plotë mbi serverin e vërtetë me të dhëna demo (APP_DEMO=true), i njëjti në Windows, Linux, Android dhe iPhone:
//   flutter test integration_test/full_test.dart -d linux --dart-define=SERVER=localhost:8080
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/core/money.dart';
import 'package:marketetos/main.dart' as app;
import 'package:marketetos/pages/settings.dart' show themeMode;
import 'package:marketetos/shell.dart' as shell;
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

const server = String.fromEnvironment('SERVER', defaultValue: 'localhost:8080'), shots = String.fromEnvironment('SHOTS');

/// Kablloja e rrjetit: një ndërmjetës që mund të shkëputet gjatë provës.
class Wire {
  late ServerSocket _s;
  int port = 0;
  final _open = <Socket>[];
  Future<void> plug() async {
    _s = await ServerSocket.bind('127.0.0.1', port);
    port = _s.port;
    final to = server.split(':');
    _s.listen((a) async {
      _open.add(a);
      try {
        final b = await Socket.connect(to[0], int.parse(to[1]));
        _open.add(b);
        a.listen(b.add, onDone: b.destroy, onError: (_) => b.destroy());
        b.listen(a.add, onDone: a.destroy, onError: (_) => a.destroy());
      } catch (_) {
        a.destroy();
      }
    }, onError: (_) {});
  }

  Future<void> cut() async {
    await _s.close();
    for (final s in _open) {
      s.destroy();
    }
    _open.clear();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final wire = Wire();

  testWidgets('kalimi i plotë', (t) async {
    Future<void> tick([int ms = 60]) => t.pump(Duration(milliseconds: ms));
    Future<void> shot(String n) async {
      if (shots.isEmpty) return;
      await tick(400);
      await Process.run('import', ['-window', 'root', '$shots/$n.png']);
    }

    Future<void> wait(Finder f, {int s = 8, bool gone = false}) async {
      final end = DateTime.now().add(Duration(seconds: s));
      while (f.evaluate().isEmpty != gone) {
        if (DateTime.now().isAfter(end)) {
          final seen = [for (final e in find.byType(Text).evaluate()) (e.widget as Text).data].nonNulls.take(60).join(' | ');
          await shot('gabim');
          fail('${gone ? 'Nuk u largua' : 'Nuk u shfaq'}: $f\nNë ekran: $seen');
        }
        await tick();
      }
      await tick(250);
    }

    Finder btn(String label) => find.widgetWithText(Btn, label).hitTestable();
    Future<void> tap(Finder f) async {
      if (f.evaluate().isEmpty) await wait(f);
      await t.tap(f.last);
      await tick(350);
    }

    // Në telefon tastiera hapet me animacion dhe e zhvendos faqen, prandaj pritet derisa elementi të jetë i prekshëm.
    Future<void> see(Finder f) async {
      await wait(f);
      for (var i = 0; i < 20; i++) {
        await t.ensureVisible(f.last);
        await tick(200);
        if (f.hitTestable().evaluate().isNotEmpty) return;
      }
    }

    Future<void> type(String label, String v) async {
      final f = find.byKey(ValueKey('f:$label'));
      await see(f);
      await tap(f.hitTestable());
      await see(f);
      await t.enterText(f.hitTestable().last, v);
      await tick();
    }

    Future<void> press(String label) async {
      await see(find.widgetWithText(Btn, label));
      await tap(btn(label));
    }

    void step(String s) => debugPrint('✓ $s');
    Future<int> count() async => ((await api.call('/sales') as Map)['totals'] as Map)['count'] as int;
    Future<void> go(String p) async {
      shell.page.value = p;
      await tick(300);
    }

    await wire.plug();
    final db = File('${(await getTemporaryDirectory()).path}/prova-${DateTime.now().millisecondsSinceEpoch}.db');
    await app.boot(db.path);
    if (const bool.fromEnvironment('DARK')) themeMode.value = ThemeMode.dark;
    await t.pumpWidget(const app.MarketetOS());
    await wait(find.text('Lidhu me serverin'));
    await shot('01-serveri');
    await type('Adresa e serverit', 'localhost:1');
    await press('Vazhdo');
    await wait(find.textContaining('Serveri nuk u gjet'));
    await type('Adresa e serverit', '127.0.0.1:${wire.port}');
    await press('Vazhdo');
    await wait(find.text('Kyçuni'));
    await shot('02-kycja');
    step('adresa e serverit');

    Future<void> login(String u) async {
      await type('Përdoruesi', u);
      await type('Fjalëkalimi', 'demo1234');
      await press('Kyçu');
      await wait(find.textContaining('Mirë se erdhe'));
    }

    await login('pronari');
    await wait(find.text('Shitjet sot'));
    await shot('03-kryefaqja');
    step('kyçja dhe paneli');

    const pages = {'sales': 'Statusi', 'shifts': 'Barazimi i arkave', 'products': 'Stoku', 'stock': 'Afër përfundimit', 'supply': 'Distributori', 'customers': 'Agim Berisha', 'finance': 'Fitimi neto', 'reports': 'Orët më të ngarkuara', 'staff': 'Arta Krasniqi', 'audit': 'Çfarë', 'settings': 'Kjo pajisje'};
    for (final e in pages.entries) {
      await go(e.key);
      await wait(find.text(e.value));
      expect(t.takeException(), isNull, reason: e.key);
      await shot('faqja-${e.key}');
      step('faqja ${e.key}');
    }

    /* ── Arka ── */
    await go('pos');
    await wait(find.text('Skanoni produktin e parë.').or(find.textContaining('Shporta (')));
    final phone = find.textContaining('Shporta (').evaluate().isNotEmpty;
    // Skaneri USB/Bluetooth: vetëm tastierë, pa prekur asnjë fushë.
    Future<void> scan(String c) async {
      FocusManager.instance.primaryFocus?.unfocus();
      await tick();
      for (final ch in c.split('')) {
        await t.sendKeyEvent(LogicalKeyboardKey.digit8, character: ch);
      }
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await tick();
    }

    Future<void> total(String v) => wait(find.text(v));
    Future<void> payCash(String? given) async {
      if (phone) await tap(find.textContaining('Shporta ('));
      await press('Cash');
      if (given != null) await type('Klienti dha', given);
      await tick();
      await press('Përfundo (Enter)');
    }

    final before = await count();
    await scan('5449000000439');
    await scan('2*3830001000011');
    await scan('2000101012504');
    await total('12,71 €'); // 1,70 + 2×1,19 + 1,25 kg × 6,90
    await shot('04-arka');
    await payCash('20');
    await wait(find.textContaining('Kusuri 7,29'));
    expect(await count(), before + 1);
    step('shitja me skaner, sasi dhe peshore');

    await wire.cut();
    for (var i = 1; i <= 2; i++) {
      await scan('3830001000028');
      await payCash(null);
      await wait(find.text('$i pa dërguar'), s: 20);
    }
    expect(find.text('Pa internet'), findsOneWidget);
    await shot('05-pa-internet');
    // Aplikacioni rihapet pa internet: sesioni, katalogu dhe radha janë në pajisje.
    await session.start();
    await tick(400);
    await wait(find.text('2 pa dërguar'));
    await wire.plug();
    await session.tick();
    await wait(find.text('2 pa dërguar'), gone: true, s: 25);
    expect(await count(), before + 3);
    step('pa internet: ruhet, pastaj dërgohet një herë');

    await go('home');
    await go('pos');
    await scan('5449000000439');
    if (phone) await tap(find.textContaining('Shporta ('));
    await press('Me borxh ose pagesë e ndarë');
    await type('Kërko klientin', 'agim');
    await tap(find.descendant(of: find.byType(ListTile), matching: find.text('Agim Berisha')));
    await press('Përfundo shitjen');
    await wait(find.textContaining('u regjistrua'));
    expect(await count(), before + 4);
    step('shitja me borxh');

    if (phone) await tap(find.textContaining('Shporta ('));
    await press('Mbyll arkën');
    await type('Sa para ka realisht në sirtar?', '100');
    await press('Mbyll arkën');
    await wait(find.text('Arka u mbyll'));
    await shot('06-mbyllja');
    await press('Mbaro');
    await wait(find.text('Paratë në sirtar në fillim'));
    step('mbyllja e arkës');

    /* ── Kthimi, pranimi, produkti ── */
    await go('sales');
    await tap(find.text('#${((await api.call('/sales') as Map)['rows'] as List).first['number']}'));
    await press('Kthim malli');
    await press('Krejt');
    await type('Arsyeja', 'Prova');
    await press('Kthe 1,70 €');
    await wait(find.textContaining('Kthimi u regjistrua'));
    await tap(find.byTooltip('Mbyll'));
    step('kthimi i mallit');

    Future<double> stock(String n) async => ((await api.call('/products') as List).firstWhere((p) => (p as Map)['name'] == n)['qty'] as num).toDouble();
    final rice = await stock('Oriz 1kg');
    await go('supply');
    await press('Prano mall');
    await see(find.byWidgetPredicate((w) => w is Sel && w.label == 'Distributori'));
    await tap(find.byWidgetPredicate((w) => w is Sel && w.label == 'Distributori').hitTestable());
    await tap(find.text('Distributori Qendror'));
    await type('Kërko produktin', 'oriz');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await tick(300);
    await type('Sasia: Oriz 1kg', '12');
    await shot('07-pranimi');
    await see(find.textContaining('Prano, '));
    await tap(find.textContaining('Prano, ').hitTestable());
    await wait(find.text('Malli u fut në stok.'));
    expect(await stock('Oriz 1kg'), round3(rice + 12));
    step('pranimi i mallit');

    await go('products');
    await press('Produkt i ri');
    await type('Emri', 'Prova Çaj');
    await type('Çmimi i shitjes', '2,35');
    await shot('08-produkti');
    await press('Ruaj');
    await wait(find.text('Produkti u shtua.'));
    await type('Emri ose barkodi', 'prova çaj');
    await wait(find.text('2,35 €'));
    step('produkti i ri');

    await go('settings');
    await see(find.text('Printo provën'));
    final paper = <int>[];
    final printer = await ServerSocket.bind('127.0.0.1', 0);
    printer.listen((s) => s.listen(paper.addAll, onDone: s.destroy));
    local
      ..set('printMode', 'net')
      ..set('printerIp', '127.0.0.1:${printer.port}');
    await press('Printo provën');
    await tick(600);
    expect(latin1.decode(paper), contains('Prova e printerit'));
    step('printeri në rrjet');

    /* ── Përdoruesi tjetër ── */
    await tap(find.byTooltip('Dil'));
    await wait(find.text('Kyçuni'));
    expect(local.get('token'), isNull);
    await login('arketari');
    if (find.text('Menyja').evaluate().isNotEmpty) await tap(find.text('Menyja'));
    expect(find.text('Financat'), findsNothing);
    expect(find.text('Shitjet e mia sot'), findsOneWidget);
    expect(t.takeException(), isNull);
    step('arkëtari sheh vetëm të vetat');
    await wire.cut();
  }, timeout: const Timeout(Duration(minutes: 6)));
}


extension on Finder {
  Finder or(Finder o) => find.byElementPredicate((e) => evaluate().contains(e) || o.evaluate().contains(e));
}

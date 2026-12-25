// Ndryshimet e 1.5.0: hapja te arka, menyja, fshirja me zgjedhje, stoku te produkti, pagesa me ose pa faturë, logoja dhe madhësia e shumës.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/files.dart';
import 'package:marketetos/main.dart' show printer;
import 'package:marketetos/pages/pos.dart' show SumBar;
import 'package:marketetos/shell.dart' as shell;
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import 'drive.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('1.5.0', (t) async {
    final d = Drive(t), wire = Wire(), printed = <Uint8List>[];
    Finder btn(String s) => find.byWidgetPredicate((w) => w is Btn && w.label == s);
    Future<List<J>> rows(String path) async => J.list(await api.call(path));
    Future<J> product(String n) async => (await rows('/products?storeId=${session.store.s('id')}')).firstWhere((p) => p.s('name') == n);
    Future<int> sales() async => J.of(J.of(await api.call('/sales')).m['totals']).i('count');
    bool phone() => find.byTooltip('Largo menynë').evaluate().isEmpty && find.byTooltip('Shfaq menynë').evaluate().isEmpty;
    Future<void> basket() async {
      if (phone() && find.byTooltip('Mbyll shportën').evaluate().isEmpty) await d.tap(find.textContaining('Shporta ('));
    }

    await wire.plug();
    await d.start('127.0.0.1:${wire.port}', 'v15');
    printer
      ..printers = (() async => const [Printer(url: 'p', name: 'POS-58', isDefault: true)])
      ..direct = (p, layout, name) async {
        printed.add(await layout(PdfPageFormat(80 * PdfPageFormat.mm, 297 * PdfPageFormat.mm, marginLeft: 16 * PdfPageFormat.mm, marginRight: 16 * PdfPageFormat.mm)));
        return true;
      };

    /* ── Hapja ── */
    await d.login('pronari', 'demo1234');
    await d.ready();
    expect(shell.page.value, 'pos');
    await d.wait(find.textContaining('Skanoni produktin e parë').or(find.textContaining('Shporta (0)')));
    await d.shot('1-hapja');
    d.step('programi hapet te arka');

    /* ── Menyja ── */
    if (!phone()) {
      final wide = t.getSize(find.byType(SumBar)).width;
      await d.tap(find.byTooltip('Largo menynë'));
      expect(find.text('Raportet'), findsNothing);
      expect(t.getSize(find.byType(SumBar)).width, greaterThanOrEqualTo(wide));
      expect(local.flag('menuHidden'), isTrue);
      await d.shot('2-pa-menu');
      await d.tap(find.byTooltip('Shfaq menynë'));
      expect(find.text('Raportet'), findsOneWidget);
      d.step('menyja largohet dhe kthehet');
    }

    /* ── Pagesa: Enter printon, «Përfundo» jo ── */
    final before = await sales();
    await d.scan('2*5449000000439');
    await basket();
    await d.shot('3-shporta');
    await d.press('Cash');
    await d.type('Klienti dha', '10');
    await d.shot('4-pagesa');
    await t.testTextInput.receiveAction(TextInputAction.done); // Enter
    await d.said('Po printohet fatura');
    await d.until(() => printed.length == 1, 'fatura nuk u printua');
    await d.wait(find.byKey(const ValueKey('change')).or(find.text('Kusuri')));
    await basket();
    await d.wait(find.text('Klienti dha'));
    await d.shot('5-kusuri');
    expect(t.widget<Amount>(find.byKey(const ValueKey('change'))).text, '6,60 €');
    if (phone()) await d.tap(find.byTooltip('Mbyll shportën'));

    await d.scan('5449000000439');
    expect(find.text('Klienti dha'), findsNothing, reason: 'shitja e re e largon të vjetrën');
    await basket();
    await d.press('Cash');
    await d.press('Përfundo');
    await d.said('u regjistrua');
    expect((await sales(), printed.length), (before + 2, 1));
    if (phone()) await d.tap(find.byTooltip('Mbyll shportën').or(find.textContaining('Shporta (')));
    d.step('Enter: shitja dhe fatura; «Përfundo»: vetëm shitja');

    // Kartela: Enter-i i skanerit nuk e konfirmon, i tastierës po.
    if (phone() && find.byTooltip('Mbyll shportën').evaluate().isNotEmpty) await d.tap(find.byTooltip('Mbyll shportën'));
    await d.scan('5449000000439');
    await basket();
    await d.press('Kartelë');
    await d.wait(btn('Përfundo'));
    await d.tick(600);
    for (final k in [LogicalKeyboardKey.digit3, LogicalKeyboardKey.digit8, LogicalKeyboardKey.enter]) {
      await t.sendKeyEvent(k, character: k == LogicalKeyboardKey.enter ? null : k.keyLabel);
    }
    await d.tick(500);
    expect(await sales(), before + 2);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await d.until(() => printed.length == 2, 'kartela nuk u konfirmua me Enter');
    expect(await sales(), before + 3);
    if (phone() && find.byTooltip('Mbyll shportën').evaluate().isNotEmpty) await d.tap(find.byTooltip('Mbyll shportën'));

    await d.scan('5449000000439');
    await basket();
    await d.press('Me borxh');
    expect(find.text('Paguan cash'), findsNothing);
    await d.press('Përfundo');
    await d.said('Zgjidhni klientin');
    await d.tap(find.descendant(of: find.byType(ListTile), matching: find.text('Agim Berisha')));
    await d.shot('6-borxhi');
    await d.press('Përfundo');
    await d.said('u regjistrua');
    expect((await sales(), printed.length), (before + 4, 2));
    d.step('kartela dhe borxhi me të njëjtët butona; pagesa e ndarë nuk është më');

    /* ── Printeri mungon: shitja mbetet ── */
    final good = printer.printers;
    printer.printers = () async => const [];
    if (phone() && find.byTooltip('Mbyll shportën').evaluate().isNotEmpty) await d.tap(find.byTooltip('Mbyll shportën'));
    await d.scan('5449000000439');
    await basket();
    await d.press('Cash');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await d.said('Nuk ka printer');
    expect(await sales(), before + 5);
    printer.printers = good;
    await basket();
    await d.press('Printo faturën');
    await d.until(() => printed.length == 3, 'fatura nuk u printua përsëri');
    d.step('pa printer shitja ruhet dhe fatura printohet më vonë');

    /* ── Stoku te produkti ── */
    await d.go('products');
    final cola = (await product('Coca-Cola 1.5L')).n('qty');
    await d.tap(find.text('Coca-Cola 1.5L'));
    await d.type('Stoku tani', '-4');
    await d.press('Ruaj');
    expect(find.text('Stoku tani'), findsOneWidget);
    await d.type('Stoku tani', '4,5');
    await d.press('Ruaj');
    await d.said('të plota');
    await d.type('Stoku tani', '${(cola - 6).round()}');
    await d.wait(find.textContaining('hiqen 6 copë'));
    await d.shot('7-stoku');
    await d.press('Ruaj');
    await d.said('Produkti u ruajt');
    await d.wait(find.text('Emri'), gone: true);
    expect((await product('Coca-Cola 1.5L')).n('qty'), cola - 6);
    // Pa ndryshuar stokun nuk shënohet asnjë lëvizje.
    final moves = (await rows('/stock/movements?storeId=${session.store.s('id')}')).length;
    await d.tap(find.text('Coca-Cola 1.5L'));
    await d.press('Ruaj');
    await d.wait(find.text('Emri'), gone: true);
    expect((await rows('/stock/movements?storeId=${session.store.s('id')}')).length, moves);
    d.step('stoku ndryshohet te produkti');

    // Pa server: stoku mbetet në radhë dhe arrin pastaj.
    await wire.cut();
    await api.call('/info').then((_) {}, onError: (_) {});
    await d.tap(find.text('Coca-Cola 1.5L'));
    await d.type('Stoku tani', '${(cola - 10).round()}');
    await d.press('Ruaj');
    await d.wait(find.text('Emri'), gone: true);
    await wire.plug();
    await session.tick();
    await d.until(() => offline.of(session.businessId).isEmpty, 'stoku nuk u dërgua', s: 25);
    expect((await product('Coca-Cola 1.5L')).n('qty'), cola - 10);
    d.step('stoku pa server arrin më vonë');

    /* ── Korrigjimi i stokut pa arsye ── */
    await d.go('stock');
    await d.tap(find.text('Kifle'));
    await d.press('Ruaj');
    expect(find.text('Arsyeja'), findsOneWidget, reason: 'sasia duhet gjithmonë');
    await d.type('Sasia (copë)', '3');
    await d.press('Ruaj');
    await d.said('Stoku u korrigjua');
    final move = (await rows('/stock/movements?storeId=${session.store.s('id')}')).first;
    expect((move.n('qty'), move.sn('note')), (3.0, null));
    final last = (await rows('/audit')).firstWhere((a) => a.s('action') == 'stock.adjust').s('summary');
    expect(last, allOf(contains('Kifle +3'), isNot(contains('('))));
    await d.go('home');
    await d.go('stock');
    await d.tab('Lëvizjet');
    await d.wait(find.text('Korrigjim'));
    expect(find.text('null'), findsNothing);
    d.step('stoku korrigjohet edhe pa arsye');

    /* ── Fshirja me zgjedhje ── */
    await d.go('home');
    await d.go('products');
    final n = (await rows('/products')).length;
    await d.type('Emri ose barkodi', 'i');
    Finder box(String name) => find.descendant(of: find.ancestor(of: find.text(name), matching: find.byType(Table)), matching: find.byType(Checkbox));
    await d.wait(box('Biskota 250g'));
    await d.tap(box('Biskota 250g').at(1));
    await d.tap(box('Biskota 250g').at(2));
    await d.wait(find.text('2 produkte të zgjedhura'));
    await d.shot('8-zgjedhja');
    await d.tap(find.byWidgetPredicate((w) => w is Btn && w.label.startsWith('Fshi 2')));
    await d.wait(find.textContaining('kanë ende mall'));
    await d.press('Fshi');
    await d.said('2 produkte u fshinë');
    expect((await rows('/products')).length, n - 2);
    await d.go('home');
    await d.go('products');
    await d.wait(find.byType(Checkbox));
    await d.tap(find.byType(Checkbox).first);
    await d.wait(find.text('${n - 2} produkte të zgjedhura'));
    t.state<ScrollableState>(find.descendant(of: find.byType(PageBody), matching: find.byType(Scrollable)).first).position.jumpTo(0);
    await d.tick(600);
    await d.type('Emri ose barkodi', 'oriz');
    await d.wait(find.text('1 produkt i zgjedhur'));
    await d.tap(find.byWidgetPredicate((w) => w is Btn && w.label.startsWith('Hiq')));
    expect(find.textContaining('zgjedhur'), findsNothing);
    d.step('fshirja e disa produkteve; filtri kufizon zgjedhjen');

    /* ── Cilësimet: logoja, shuma, pozicioni ── */
    await d.go('settings');
    final logo = img.Image(width: 400, height: 400, numChannels: 4);
    img.fillCircle(logo, x: 200, y: 200, radius: 190, color: img.ColorRgba8(10, 70, 60, 255));
    pickDoc = (_) async => (name: 'logo.png', bytes: img.encodePng(logo));
    await d.press('Zgjidh foton');
    await d.said('Logoja u ruajt');
    expect(printer.logo(session.businessId), isNotNull);
    await d.see(find.text('Logoja në faturë'));
    await d.shot('9-logoja');
    pickDoc = (_) async => (name: 'x.png', bytes: Uint8List.fromList([1, 2]));
    await d.press('Ndërro');
    await d.said('Fotoja nuk u hap');
    await d.choose('Madhësia e shumës te arka', 'Më e madhe');
    expect(local.get('sumSize'), 'l');
    await d.shot('10-shuma');
    await d.tap(find.byTooltip('Djathtas 1 mm'));
    await d.tap(find.byTooltip('Djathtas 1 mm'));
    await d.wait(find.text('2 mm djathtas'));
    await d.shot('11-printeri');
    await d.press('Printo provën');
    await d.until(() => printed.length == 4, 'prova nuk u printua');
    if (Platform.environment['PDF_DIR'] case final x?) {
      File('$x/shitja.pdf').writeAsBytesSync(printed.first);
      File('$x/prova.pdf').writeAsBytesSync(printed.last);
    }
    await d.press('Hiqe');
    await d.said('Logoja u hoq');
    expect(printer.logo(session.businessId), isNull);
    d.step('logoja, madhësia e shumës, pozicioni dhe prova');

    /* ── Rolet ── */
    Future<void> out() async {
      await d.tap(find.byTooltip('Dil'));
      await d.tick(400);
      if (btn('Dil').evaluate().isNotEmpty) await d.tap(btn('Dil'));
      await d.wait(find.text('Kyçuni'));
    }

    await out();
    await d.login('depoisti', 'demo1234');
    await d.ready();
    expect(shell.page.value, 'home', reason: 'depoisti nuk shet');
    await d.go('products');
    await d.wait(find.byType(Checkbox));
    await out();
    await d.login('arketari', 'demo1234');
    await d.ready();
    expect(shell.page.value, 'pos');
    await d.go('settings');
    expect(find.text('Logoja në faturë'), findsNothing);
    await expectLater(api.call('/products/delete', body: {'ids': ['00000000-0000-4000-8000-000000000001']}), throwsA(predicate((e) => '$e'.contains('leje'))));
    await expectLater(api.call('/settings/logo', method: 'DELETE'), throwsA(predicate((e) => '$e'.contains('leje'))));
    d.step('rolet: arkëtari te arka, depoisti te kryefaqja, pa të drejta të huaja');
  });
}

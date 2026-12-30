// 1.6.0: kutia «Kërko ose pyet», «Kërkon vëmendje», porosia e gatshme, menyja e ndarë dhe butonat e kartelës.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/ask.dart';
import 'package:marketetos/core/dates.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/money.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/pages/ask.dart';
import 'package:marketetos/shell.dart' as shell;
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';

import 'drive.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('1.6.0', (t) async {
    final d = Drive(t), wire = Wire();
    const box = 'Kërko ose pyet';
    Finder dialog(Finder f) => find.descendant(of: find.byType(Dialog), matching: f);
    Future<List<J>> rows(String path) async => J.list(await api.call(path));
    Future<J> product(String n) async => (await rows('/products?storeId=${session.store.s('id')}')).firstWhere((p) => p.s('name') == n);
    Future<J> home() async => J.of(await api.call('/dashboard'));
    bool phone() => find.byTooltip('Largo menynë').evaluate().isEmpty && find.byTooltip('Shfaq menynë').evaluate().isEmpty;
    Future<void> open() async {
      await d.tap(find.byTooltip(box).or(find.byType(AskField)));
      await d.wait(find.byKey(const ValueKey('f:$box')));
    }

    Future<void> ask(String s) async {
      if (find.byKey(const ValueKey('f:$box')).evaluate().isEmpty) await open();
      await t.enterText(find.byKey(const ValueKey('f:$box')), s);
      await d.tick(200);
    }

    Future<void> enter() async {
      await t.testTextInput.receiveAction(TextInputAction.search);
      await d.tick(400);
    }

    Future<void> close() => d.tap(dialog(find.byTooltip('Mbyll')).last);
    Finder card(String name) => find.byKey(ValueKey('ask:$name'));
    Finder answer(Ask a) => find.byKey(ValueKey('answer:${a.name}'));
    Finder within(Finder a, Finder f) => find.descendant(of: a, matching: f);

    await wire.plug();
    await d.start('127.0.0.1:${wire.port}', 'v16');
    await d.login('pronari', 'demo1234');
    await d.ready();

    /* ── Te arka: vetëm lupa, dhe skaneri nuk humb asnjë kod ── */
    final coca = await product('Coca-Cola 1.5L'), oil = await product('Oriz 1kg');
    expect(find.byType(AskField), findsNothing);
    int cart() => J.list(local.json(session.own('cart'))).fold(0, (a, l) => a + l.n('qty').round());
    await d.scan('5449000000439');
    expect(cart(), 1);
    await d.shot('1-arka');
    await ask('5449000000439');
    await enter();
    await d.wait(card(coca.s('id')));
    expect(cart(), 1, reason: 'kodi te kutia nuk shet');
    expect(t.widget<TextField>(find.byKey(const ValueKey('f:$box'))).controller!.selection.end, 13, reason: 'kodi tjetër e zëvendëson');
    await close();
    await d.scan('5449000000439');
    expect(cart(), 2, reason: 'pas kutisë skaneri vazhdon te shitja');
    if (!phone()) {
      final field = find.byKey(const ValueKey('f:Skano ose kërko produkt'));
      await d.tap(field);
      await open();
      await close();
      await d.until(() => t.widget<TextField>(field).focusNode!.hasFocus, 'fokusi nuk u kthye te skanimi');
    }
    d.step('arka: lupa, skanimi para, gjatë dhe pas kutisë');

    /* ── Butonat e kartelës ── */
    if (phone() && find.byTooltip('Mbyll shportën').evaluate().isEmpty) await d.tap(find.textContaining('Shporta ('));
    final before = J.of(J.of(await api.call('/sales')).m['totals']).i('count');
    await d.press('Kartelë');
    await d.wait(find.textContaining('Çka tregoi'));
    expect(dialog(find.text('Anulo')), findsNothing);
    await d.shot('2-kartela');
    await d.press('Pagesa nuk u bë');
    expect(cart(), 2, reason: 'shporta mbetet');
    expect(J.of(J.of(await api.call('/sales')).m['totals']).i('count'), before);
    await d.press('Kartelë');
    await d.press('U pagua');
    await d.said('u regjistrua');
    final sold = J.of(await api.call('/sales')).l('rows').first;
    expect((sold.s('methods'), cart()), ('card', 0));
    d.step('kartela: nuk u bë, pastaj u pagua');

    /* ── Menyja ── */
    Future<void> menu() async {
      if (phone()) await d.tap(find.text('Menyja'));
    }

    Future<void> done() async {
      if (phone()) await d.tap(find.byTooltip('Mbyll'));
    }

    await menu();
    await d.shot('3-menyja-mbyllur');
    for (final x in ['SHITJA', 'MALLI', 'PARATË', 'Klientët', 'Furnizimi', 'Më shumë']) {
      await d.see(find.text(x));
    }
    expect(find.text('Historia'), findsNothing);
    await d.tap(find.text('Më shumë'));
    await d.see(find.text('Historia'));
    await d.shot('3-menyja');
    await d.tap(find.text('Më shumë'));
    expect(find.text('Historia'), findsNothing);
    await done();
    await d.go('settings');
    await menu();
    expect(find.text('Punëtorët'), findsOneWidget, reason: 'grupi rri i hapur kur faqja është brenda');
    await done();
    d.step('menyja e ndarë');

    /* ── Kërkon vëmendje dhe porosia e gatshme ── */
    await d.go('home');
    await d.see(find.text('Kërkon vëmendje'));
    expect(find.text('Shitjet gjithsej'), findsNothing);
    var wait = (await home()).j('toOrder');
    await d.see(find.textContaining('janë afër fundit'));
    await d.shot('4-kryefaqja');
    await d.press('Porosit');
    await d.wait(dialog(find.text('Ruaj dhe dërgo')));
    await d.shot('5-porosia');
    final first = (await rows('/supply/suggestions?storeId=${session.store.s('id')}')).firstWhere((s) => s.has('supplierId')), old = (await rows('/supply/orders')).length;
    await d.type('Porosit: ${first.s('name')}', '-3');
    await d.tap(dialog(d.button('Ruaj dhe dërgo')).first);
    await d.tick(400);
    expect((await rows('/supply/orders')).length, old, reason: 'sasia negative nuk ruhet');
    clearToasts();
    await d.type('Porosit: ${first.s('name')}', '17');
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copied = (c.arguments as Map)['text'] as String;
      return null;
    });
    // Klikimi i dyfishtë nuk bën dy porosi.
    final send = dialog(d.button('Ruaj dhe dërgo')).first;
    await t.tap(send, warnIfMissed: false);
    await t.tap(send, warnIfMissed: false);
    await d.until(() => copied != null, 'teksti nuk u kopjua');
    await d.tick(600);
    final orders = await rows('/supply/orders');
    expect(orders.length, old + 1);
    expect(copied, allOf(contains('Market Demo'), contains('#${orders.first.i('number')}'), contains('- ${first.s('name')}: 17 ')));
    while (find.byType(Dialog).evaluate().isNotEmpty) {
      await d.tap(dialog(find.byTooltip('Mbyll')).last);
    }
    final now = (await home()).j('toOrder');
    expect(now.i('count'), lessThan(wait.i('count')), reason: 'çka u porosit nuk kërkohet dy herë');
    await d.until(() => now.i('count') > 0 || find.textContaining('afër fundit').evaluate().isEmpty, 'rreshti nuk u freskua');
    wait = now;
    d.step('porosia e gatshme, me gabim, klikim të dyfishtë dhe tekst');

    /* ── Kutia: produkti ── */
    await d.go('supply');
    await open();
    await d.wait(find.text('Sa shita sot?'));
    await d.shot('6-kutia-bosh');
    await ask('koka kola');
    await d.wait(card(coca.s('id')));
    await d.wait(within(card(coca.s('id')), find.text(money(coca.n('salePrice')))));
    await ask('qumsht');
    await d.wait(find.textContaining('Blerja e fundit'));
    expect(find.textContaining('Distributori Qendror, '), findsWidgets);
    await d.shot('7-kutia-produkti');
    await ask('coca 1.5');
    await d.tap(dialog(find.text('Ndrysho çmimin')));
    await d.type('Çmimi i shitjes', '1,85');
    await d.press('Ruaj');
    await d.said('Çmimi u ndryshua');
    await d.wait(within(card(coca.s('id')), find.text(money(1.85))));
    await d.tap(dialog(find.text('Korrigjo stokun')));
    await d.type('Sasia (copë)', '2');
    await d.press('Ruaj');
    await d.said('Stoku u korrigjua');
    expect((await product('Coca-Cola 1.5L')).n('qty'), coca.n('qty') - 2 + 2);
    await ask('oriz');
    await d.tap(dialog(d.button('Porosit')));
    await d.type('Porosit: Oriz 1kg', '5');
    await d.shot('8-porosia-e-nje-produkti');
    if (find.text('Zgjidh distributorin…').evaluate().isNotEmpty) await d.choose('Distributori', 'Distributori Qendror');
    await d.press('Vetëm ruaj');
    await d.said('Porosia u ruajt');
    expect(J.of(await api.call('/supply/orders/${(await rows('/supply/orders')).first.s('id')}')).l('items').map((i) => (i.s('productId'), i.n('qty'))), [(oil.s('id'), 5.0)]);
    d.step('kutia: çmimi, stoku dhe porosia e një produkti');

    /* ── Pyetjet ── */
    final all = await home(), month = '${today().substring(0, 8)}01';
    Future<void> check(String text, Ask a, Object shown) async {
      await ask(text);
      await d.wait(within(answer(a), shown is Finder ? shown : find.text('$shown')).or(within(answer(a), find.textContaining('$shown'))));
    }

    await check('sa shita sot', Ask.sales, money(all.j('today').n('revenue')));
    await check('sa shita dje?', Ask.sales, money(all.j('yesterday').n('revenue')));
    await d.shot('9-pyetja');
    await check('sa fitova kete muaj', Ask.profit, money(J.of(J.of(await api.call('/reports/sales?from=$month&to=${today()}')).m['totals']).n('profit')));
    await check('cilat shiten me shume', Ask.top, all.l('top').first.s('name'));
    await check('kush shiti me shume sot', Ask.seller, 'Pronari Demo');
    await check('sa para ka ne arke', Ask.till, money(all.l('tills').fold<double>(0, (a, x) => a + x.n('cash'))));
    await check('a ka mungesa', Ask.shortage, 'Diferencat');
    await check('qka po mbaron', Ask.low, all.l('lowStock').first.s('name'));
    await check('çka skadon', Ask.expiring, all.l('expiring').first.s('product'));
    await check('çka nuk shitet', Ask.dead, 'Pa asnjë shitje');
    await check('kush me ka borxh', Ask.debtors, money(all.j('customerDebt').n('total')));
    await d.shot('10-borxhet');
    await check('sa u kam borxh distributoreve', Ask.owed, money(all.j('supplierDebt').n('total')));
    await check('sa shpenzova kete muaj', Ask.spent, money((await rows('/expenses?from=$month&to=${today()}')).fold<double>(0, (a, x) => a + x.n('amount'))));
    await ask('sa është ora');
    await d.wait(find.textContaining('nuk e di ende'));
    await ask('zzzxq');
    await d.wait(find.textContaining('Nuk u gjet asgjë'));
    d.step('dymbëdhjetë pyetjet japin të njëjtat shuma si faqet');

    /* ── Faqet, veprimet, klienti, distributori, fatura ── */
    await ask('cilesimet');
    await enter();
    await d.until(() => shell.page.value == 'settings' && find.byType(Dialog).evaluate().isEmpty, 'faqja nuk u hap');
    for (final (text, page, shown) in [('prano mall', 'supply', 'Prano mall në'), ('porosi e re', 'supply', 'Porosi e re'), ('shpenzim', 'finance', 'Shpenzim i ri,'), ('klient i ri', 'customers', 'Klient i ri'), ('distributor i ri', 'supply', 'Distributor i ri')]) {
      await ask(text);
      await enter();
      await d.wait(dialog(find.textContaining(shown)));
      expect(shell.page.value, page);
      await d.tap(dialog(find.byTooltip('Mbyll')).last);
      await d.wait(find.byType(Dialog), gone: true);
    }
    await ask('klient');
    await enter();
    await d.until(() => shell.page.value == 'customers' && find.byType(Dialog).evaluate().isEmpty, 'klient: faqja, jo dritarja');
    await ask('inventar');
    await enter();
    await d.wait(find.textContaining('skanoni ose kërkoni produktin dhe shkruani'));
    // Edhe kur faqja është tashmë e hapur.
    await ask('çka skadon');
    await d.tap(dialog(find.text('Shihi skadencat')));
    await d.wait(find.textContaining('Llogaritet nga datat'));
    await ask('agim');
    await d.tap(dialog(find.text('Agim Berisha')));
    await d.wait(dialog(find.text('Prano pagesë')));
    await close();
    await ask('qendror');
    await d.tap(dialog(find.text('Distributori Qendror')));
    await d.wait(dialog(find.text('Regjistro pagesë')));
    await close();
    await ask('#${sold.i('number')}');
    await d.tap(dialog(find.text('Shitja #${sold.i('number')}')));
    await d.wait(dialog(find.text(money(sold.n('total')))));
    await close();
    await ask('sa shita dje');
    await d.tap(dialog(find.text('Raporti')));
    await d.wait(find.text('Shitjet në kohë'));
    expect(find.text(fmtDate(today(-1))), findsWidgets, reason: 'raporti hapet për të njëjtën ditë');
    await d.see(find.text('Shitjet gjithsej'));
    d.step('faqet, veprimet, klienti, distributori dhe fatura me numër');

    /* ── Barkodi i panjohur ── */
    await ask('4006381333931');
    await enter();
    await d.tap(dialog(find.text('Krijo produkt me këtë barkod')));
    expect(t.widget<TextField>(find.descendant(of: find.byKey(const ValueKey('f:Barkodi')), matching: find.byType(TextField)).or(find.byKey(const ValueKey('f:Barkodi'))).last).controller!.text, '4006381333931');
    await d.type('Emri', 'Laps Provë');
    await d.type('Çmimi i shitjes', '0,80');
    await d.press('Ruaj');
    await d.said('Produkti u shtua');
    await d.wait(card((await product('Laps Provë')).s('id')));
    await close();
    await open();
    await d.wait(find.text('sa shita dje'));
    await close();
    if (!phone()) {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyK);
      await d.wait(find.byKey(const ValueKey('f:$box')));
      await t.sendKeyEvent(LogicalKeyboardKey.keyK);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await d.tick(400);
      expect(find.byType(Dialog), findsOneWidget, reason: 'jo dy kuti njëra mbi tjetrën');
      await close();
    }
    d.step('barkodi i panjohur, kërkimet e fundit, Ctrl + K');

    /* ── Pagesa me vonesë dhe produkti pa distributor ── */
    final firm = (await rows('/supply/suppliers')).firstWhere((x) => x.s('name') == 'Distributori Qendror').s('id'), sid = session.store.s('id');
    await api.call('/supply/purchases', body: {'id': '00000000-0000-4000-8000-00000000d0c5', 'storeId': sid, 'supplierId': firm, 'invoiceNumber': 'V-1', 'invoiceDate': today(-20), 'dueDate': today(-3), 'items': [{'productId': oil.s('id'), 'qty': 10, 'unitCost': 1.3}]});
    await api.call('/products', body: {'name': 'Pa Firmë', 'barcodes': [], 'unit': 'copë', 'salePrice': 1, 'costPrice': 0.5, 'vatRate': 18, 'minStock': 9, 'storeId': sid, 'initialStock': 2});
    await d.go('stock');
    await d.go('home');
    await d.see(find.text('Distributori Qendror: ${money(13)} me vonesë'));
    await d.shot('13-vonesa');
    await d.press('Paguaj');
    await d.wait(dialog(find.text('Regjistro pagesë')));
    await close();
    await d.go('home');
    await d.see(find.textContaining('Pa Firmë'));
    await d.press('Porosit');
    await d.wait(dialog(find.text('Pa distributor')));
    await d.shot('14-pa-distributor');
    await d.tap(dialog(d.button('Vetëm ruaj')).last);
    await d.said('Zgjidhni distributorin');
    await d.choose('Distributori', 'Distributori Qendror');
    await d.tap(dialog(d.button('Vetëm ruaj')).last);
    await d.said('Porosia u ruajt');
    expect(J.of(await api.call('/supply/orders/${(await rows('/supply/orders')).first.s('id')}')).l('items').single.s('name'), 'Pa Firmë');
    while (find.byType(Dialog).evaluate().isNotEmpty) {
      await d.tap(dialog(find.byTooltip('Mbyll')).last);
    }
    d.step('pagesa me vonesë dhe porosia pa distributor');

    /* ── Pa internet ── */
    await session.warm();
    await d.tick(1500);
    await wire.cut();
    await d.go('home');
    await ask('oriz');
    await d.wait(card(oil.s('id')), s: 15);
    await ask('sa shita sot');
    await d.wait(within(answer(Ask.sales), find.textContaining('Pa internet')).or(within(answer(Ask.sales), find.textContaining('nuk është ruajtur'))), s: 15);
    await ask('kush me ka borxh');
    await d.wait(within(answer(Ask.debtors), find.text('Agim Berisha')), s: 15);
    await d.shot('11-pa-internet');
    await close();
    await wire.plug();
    await d.until(() => api.online.value, 'lidhja nuk u kthye', s: 40);
    d.step('kutia pa internet');

    /* ── Arkëtari ── */
    await d.tap(find.byTooltip('Dil'));
    await d.login('arketari', 'demo1234');
    await d.entered();
    await d.ready();
    await menu();
    expect(find.text('Më shumë'), findsNothing, reason: 'vetëm Cilësimet, pa grup');
    expect(find.text('Cilësimet'), findsOneWidget);
    expect(find.text('MALLI'), findsNothing);
    await done();
    await ask('coca');
    await d.wait(card(coca.s('id')));
    await d.wait(find.text(money(1.85)));
    for (final x in ['Ndrysho çmimin', 'Korrigjo stokun', 'Porosit']) {
      expect(dialog(find.text(x)), findsNothing, reason: x);
    }
    expect(find.textContaining('Blerja e fundit'), findsNothing);
    for (final x in ['sa fitova sot', 'kush me ka borxh', 'sa u kam borxh distributoreve', 'sa para ka ne arke', 'sa shpenzova', 'çka po mbaron', 'kush shiti me shume']) {
      await ask(x);
      await d.wait(find.textContaining('Këtë e sheh vetëm'));
      expect(dialog(find.textContaining('€')), findsNothing, reason: x);
    }
    await ask('sa shita sot');
    await d.wait(within(answer(Ask.sales), find.text('Shitjet e mia sot')));
    await d.wait(within(answer(Ask.sales), find.text(money(0))));
    for (final x in ['agim', 'distributori qendror', 'prano mall', 'raportet', 'punëtorët', '4006381333932']) {
      await ask(x);
      await d.wait(find.textContaining('Nuk u gjet asgjë').or(find.textContaining('Asnjë produkt')));
    }
    await d.shot('12-arketari');
    expect(dialog(find.text('Krijo produkt me këtë barkod')), findsNothing);
    await close();
    d.step('arkëtari: çmimi dhe stoku po, fitimi dhe borxhet jo');
  }, timeout: const Timeout(Duration(minutes: 15)));
}

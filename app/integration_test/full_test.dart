// Kalim i plotë mbi serverin e vërtetë me të dhëna demo (APP_DEMO=true), i njëjti në Windows, Linux, Android dhe iPhone:
//   flutter test integration_test/full_test.dart -d linux --dart-define=SERVER=localhost:8080
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/dates.dart';
import 'package:marketetos/core/json.dart';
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
    // Serveri ka marrë adresë tjetër: ndërrohet pa pasur nevojë për të vjetrën, dhe shitjet mbeten.
    await tap(find.byTooltip('Dil'));
    await press('Dil gjithsesi');
    await wait(find.text('Serveri nuk përgjigjet'), s: 20);
    await shot('05-adresa-e-re');
    await press('Ndërro adresën');
    await wait(find.text('Lidhu me serverin'));
    expect(local.get('token'), isNull);
    await wire.plug();
    await type('Adresa e serverit', '127.0.0.1:${wire.port}');
    await press('Vazhdo');
    await login('pronari');
    await go('pos');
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

    /* ── Kyçja e ekranit ── */
    Future<void> pin(String v) async {
      for (final d in v.split('')) {
        await tap(find.byKey(ValueKey('pin:$d')).hitTestable());
      }
      await tap(find.byKey(const ValueKey('pin:Hap')).hitTestable());
    }

    await type('PIN-i i ri', '1234');
    await press('Ndiz kyçjen');
    await wait(find.textContaining('gjendet lehtë'));
    await type('PIN-i i ri', '2580');
    await press('Ndiz kyçjen');
    await wait(find.text('Kyçja e ekranit u ndez.'));
    await tap(find.byTooltip('Kyç ekranin'));
    await wait(find.textContaining('Ekrani është i kyçur'));
    expect(find.text('Printo provën').hitTestable(), findsNothing);
    await shot('09-ekrani-i-kycur');
    await pin('1111');
    await wait(find.text('PIN-i është i gabuar.'));
    await pin('2580');
    await wait(find.text('Printo provën'));
    await press('Fike');
    await wait(find.text('Ndiz kyçjen'));
    step('kyçja e ekranit me PIN');

    /* ── Produktet dhe stoku ── */
    Future<void> choose(String label, String item) async {
      final f = find.byWidgetPredicate((w) => w is Sel && w.label == label);
      await see(f);
      await tap(f.hitTestable());
      await tick(400);
      // Listat e gjata, p.sh. orët, rrotullohen.
      for (var i = 0; i < 10 && find.text(item).hitTestable().evaluate().isEmpty; i++) {
        await t.drag(find.byType(Scrollable).last, const Offset(0, -200));
        await tick(250);
      }
      await tap(find.text(item).hitTestable());
    }

    Future<void> confirm(String said) => wait(find.textContaining(said));
    Future<void> shut() async {
      await tap(find.byTooltip('Mbyll').hitTestable());
    }

    Future<void> tab(String name) async {
      final f = find.descendant(of: find.byType(Seg), matching: find.text(name));
      await see(f);
      await tap(f.hitTestable());
    }

    Future<void> search(String name) async {
      await type('Kërko produktin', name.toLowerCase());
      await t.testTextInput.receiveAction(TextInputAction.done);
      await tick(300);
    }

    Future<List<J>> rows(String path) async => J.list(await api.call(path));
    const tea = 'Prova Çaj';
    Future<J> product() async => (await rows('/products?storeId=${session.store.s('id')}')).firstWhere((p) => p.s('name') == tea);

    await go('products');
    await press('Kategoritë');
    await type('Kategori e re', 'Çajra');
    await press('Shto');
    await wait(find.text('Çajra'));
    await shut();
    await type('Emri ose barkodi', 'prova çaj');
    await tap(find.text(tea).hitTestable());
    await choose('Kategoria', 'Çajra');
    await type('Barkodi', '4006381333931');
    await type('Çmimi i shitjes', '2,55');
    await type('Stoku minimal', '10');
    await press('Ruaj');
    await confirm('Produkti u ruajt.');
    expect((await product()).n('salePrice'), 2.55);
    expect((await product()).s('category'), 'Çajra');
    step('kategoria, barkodi dhe ndryshimi i çmimit');

    Future<void> adjust(String? action, String n, String why) async {
      await type('Emri ose barkodi', 'prova');
      await tap(find.text(tea).hitTestable());
      if (action != null) await choose('Veprimi', action);
      await type('Sasia (copë)', n);
      await type('Arsyeja', why);
      await press('Ruaj');
      await confirm('Stoku u korrigjua.');
    }

    await go('stock');
    await adjust(null, '20', 'Gjetur në depo');
    await adjust('Dëmtuar ose skaduar', '2', 'U derdh');
    expect((await product()).n('qty'), 18);
    await tab('Lëvizjet');
    await wait(find.text('U derdh'));
    await tab('Inventarizimi');
    await search(tea);
    await type('Numëruar: $tea', '7');
    await shot('20-inventari');
    await press('Përfundo inventarin');
    await confirm('Inventari u ruajt, 1 produkte');
    expect((await product()).n('qty'), 7);
    await tab('Skadencat');
    await wait(find.textContaining('Llogaritet nga datat'));
    step('korrigjimi, dëmtimi, lëvizjet dhe inventari');

    /* ── Furnizimi ── */
    await go('supply');
    await tab('Distributorët dhe borxhet');
    await press('Distributor i ri');
    await type('Emri', 'Prova Furnizues');
    await type('Telefoni', '044111222');
    await press('Ruaj');
    await confirm('U ruajt.');
    await see(find.text('Prova Furnizues'));
    await tap(find.text('Prova Furnizues').hitTestable());
    await tab('Katalogu');
    await search(tea);
    await type('Çmimi nga Prova Furnizues', '1,10');
    await press('Ruaj');
    await wait(find.text('1,10 €'));
    await shut();
    step('distributori dhe katalogu i tij');

    await tab('Porositë');
    await press('Porosi e re');
    await choose('Distributori', 'Prova Furnizues');
    await tick(400);
    await search(tea);
    await type('Sasia: $tea', '10');
    await press('Ruaj porosinë');
    await confirm('Porosia u ruajt.');
    await see(find.text('Prova Furnizues'));
    await tap(find.text('Prova Furnizues').hitTestable());
    await press('Prano mallin');
    await wait(find.textContaining('Prano, 11,00'));
    await see(find.textContaining('Prano, 11,00'));
    await tap(find.textContaining('Prano, 11,00').hitTestable());
    await confirm('Malli u fut në stok.');
    expect((await product()).n('qty'), 17);
    await tab('Çfarë duhet porositur');
    await wait(find.text('Stoku duhet të mjaftojë për'));
    Future<double> debt() async => (await rows('/supply/suppliers')).firstWhere((x) => x.s('name') == 'Prova Furnizues').n('debt');
    expect(await debt(), 11);
    await tab('Distributorët dhe borxhet');
    await see(find.text('Prova Furnizues'));
    await tap(find.text('Prova Furnizues').hitTestable());
    await press('Regjistro pagesë');
    await type('Shuma', '4');
    await press('Regjistro pagesën');
    await confirm('Pagesa u regjistrua.');
    await tab('Pagesat');
    await wait(find.text('4,00 €'));
    expect(await debt(), 7);
    await shot('21-distributori');
    await shut();
    // Fatura e skanuar: zgjedhja e skedarit është e sistemit operativ, prandaj këtu provohet vetëm ruajtja dhe leximi.
    final buy = (await rows('/supply/purchases')).first.s('id');
    final pdf = Uint8List.fromList(utf8.encode('%PDF-1.4 prova'));
    await api.upload('/supply/purchases/$buy/file', 'fatura.pdf', pdf);
    expect(await api.download('/supply/purchases/$buy/file'), pdf);
    step('porosia, pranimi prej saj, borxhi, pagesa dhe fatura');

    /* ── Klientët ── */
    await go('customers');
    await press('Klient i ri');
    await type('Emri', 'Prova Klienti');
    await type('Limiti i borxhit', '30');
    await type('Borxhi nga fletorja e vjetër', '12,50');
    await press('Ruaj');
    await confirm('U ruajt.');

    /* ── Arka: hapja, zbritja, pritja, pagesa e ndarë, kartela, paratë ── */
    await go('pos');
    await type('Paratë në sirtar në fillim', '50');
    await press('Hap arkën');
    await wait(find.text('Skanoni produktin e parë.').or(find.textContaining('Shporta (')));
    Future<void> basket() async {
      if (phone) await tap(find.textContaining('Shporta ('));
    }

    Future<J> newest() async => J.of(await api.call('/sales')).l('rows').first;
    await basket();
    await press('Hyrje / dalje parash');
    await choose('Lloji', 'Hyrje (depozitë)');
    await type('Shuma', '25');
    await type('Arsyeja', 'Kusur');
    await press('Ruaj');
    await confirm('U regjistrua.');
    if (phone) await tap(find.byTooltip('Mbyll shportën'));
    await scan('4006381333931');
    await scan('5449000000439');
    await basket();
    await tap(find.byTooltip('Lëre në pritje').hitTestable());
    await wait(find.text('Në pritje (1)'));
    await press('Në pritje (1)');
    await press('Vazhdo');
    await wait(find.text('4,25 €')); // 2,55 + 1,70
    await tap(find.byTooltip('Zbritje').hitTestable());
    await press('10%');
    await wait(find.textContaining('-0,4'));
    await shot('22-zbritja');
    await press('Me borxh ose pagesë e ndarë');
    await type('Paguan cash', '1');
    await type('Paguan me kartelë', '1');
    await type('Kërko klientin', 'prova');
    await tap(find.descendant(of: find.byType(ListTile), matching: find.text('Prova Klienti')));
    await press('Përfundo shitjen');
    await confirm('u regjistrua');
    final split = await newest();
    expect(split.s('methods'), 'card,cash,credit');
    expect(split.n('discount') > 0, isTrue);
    if (find.byTooltip('Mbyll shportën').evaluate().isNotEmpty) await tap(find.byTooltip('Mbyll shportën'));
    // Kodi i shkruar me dorë, me tastierën e telefonit.
    await type('Skano ose kërko produkt', '4006381333931');
    await t.testTextInput.receiveAction(keepFocus);
    await tick(300);
    FocusManager.instance.primaryFocus?.unfocus();
    await tick(500);
    await basket();
    await press('Kartelë');
    await press('Pagesa u krye');
    await wait(find.textContaining('Skanoni produktin e parë.').or(find.textContaining('Shporta (0)')));
    final card = await newest();
    expect(card.s('methods'), 'card');
    step('zbritja, shporta në pritje, pagesa e ndarë, kartela dhe depozita');

    await go('customers');
    await tap(find.text('Prova Klienti').hitTestable());
    await press('Prano pagesë');
    await type('Shuma', '5');
    await press('Regjistro pagesën');
    await confirm('Pagesa u regjistrua.');
    final owes = (await rows('/customers')).firstWhere((c) => c.s('name') == 'Prova Klienti').n('balance');
    expect(owes, round3(12.5 + split.n('total') - 2 - 5));
    await shut();
    step('klienti i ri, borxhi i vjetër dhe pagesa e tij');

    /* ── Historia e shitjeve ── */
    await go('sales');
    await tap(find.text('#${card.i('number')}').hitTestable());
    await press('Anulo shitjen');
    await type('Arsyeja', 'Gabim');
    await press('Anulo shitjen');
    await confirm('Shitja u anulua.');
    await shut();
    await choose('Statusi', 'Të anuluara');
    await wait(find.text('#${card.i('number')}'));
    await wait(find.text('#${split.i('number')}'), gone: true);
    await choose('Statusi', 'Çdo status');
    await wait(find.text('#${split.i('number')}'));
    // Orët numërohen sipas vendit të marketit, jo sipas pajisjes që mund të jetë diku tjetër.
    final hour = J.of(await api.call('/reports/sales?from=${today()}&to=${today()}')).l('hours').lastWhere((h) => h.i('sales') > 0).i('hour');
    if (hour < 23) {
      await choose('Nga ora', 'Nga ora ${hour + 1}:00');
      await wait(find.text('#${split.i('number')}'), gone: true);
      await go('home');
      await go('sales');
      await wait(find.text('#${split.i('number')}'));
    }
    step('anulimi, filtri i statusit dhe i orës');

    /* ── Financat dhe raportet ── */
    await go('finance');
    await press('Shpenzim i ri');
    await choose('Lloji', 'Rryma');
    await type('Shuma', '33,40');
    await press('Ruaj');
    await confirm('Shpenzimi u regjistrua.');
    // Në telefon shpenzimet janë më poshtë dhe faqja i ndërton kur arrihet te to.
    final list = find.descendant(of: find.byType(PageBody), matching: find.byType(Scrollable)).first;
    for (var i = 0; i < 20 && find.text('33,40 €').evaluate().isEmpty; i++) {
      await t.drag(list, const Offset(0, -300));
      await tick(250);
    }
    await wait(find.text('33,40 €'));
    await shot('23-financat');
    // I fundit i regjistruar është i pari në listë.
    await t.ensureVisible(find.widgetWithText(Btn, 'Fshi').first);
    await tick(300);
    await t.tap(find.widgetWithText(Btn, 'Fshi').first);
    await tick(400);
    await press('Fshi');
    await wait(find.text('33,40 €'), gone: true);
    expect((await rows('/expenses')).any((e) => e.n('amount') == 33.4), isFalse);
    await go('reports');
    await wait(find.text('Orët më të ngarkuara'));
    await choose('Grupimi', 'Sipas javëve');
    await tick(500);
    await choose('Grupimi', 'Sipas muajve');
    await tick(500);
    await go('home');
    await go('reports');
    await tab('Malli që nuk lëviz');
    await wait(find.text('Pa asnjë shitje prej'));
    await go('shifts');
    await wait(find.text('Sipas punëtorëve'));
    await tab('Turnet e arkës');
    await wait(find.text('E hapur'));
    expect(t.takeException(), isNull);
    step('shpenzimi, raportet javore/mujore, malli që nuk lëviz, raporti ditor');

    /* ── Dy pika shitjeje ── */
    await go('settings');
    await press('Pikë e re');
    await type('Emri', 'Pika Dy');
    await press('Ruaj');
    await wait(find.byWidgetPredicate((w) => w is Sel && w.label == 'Pika e shitjes'));
    await press('Arkë e re');
    await type('Emri', 'Arka 2');
    await press('Ruaj');
    await see(find.text('Arka 2'));
    final two = session.stores.firstWhere((x) => x.s('name') == 'Pika Dy').s('id');
    session.setStore(session.stores.first.s('id'));
    await go('stock');
    await tab('Transferi');
    await search(tea);
    await type('Sasia: $tea', '3');
    await press('Kryej transferin');
    await confirm('Transferi u krye.');
    expect((await rows('/products?storeId=$two')).firstWhere((p) => p.s('name') == tea).n('qty'), 3);
    await go('home');
    await choose('Pika e shitjes', 'Të gjitha pikat');
    await wait(find.text('Pikat e shitjes sot'));
    await wait(find.text('Shitjet gjithsej'));
    await shot('24-dy-pika');
    step('pika e dytë, arka e dytë, transferi dhe paneli i përbashkët');

    /* ── Punëtorët ── */
    final worker = 'prova${DateTime.now().millisecondsSinceEpoch}';
    await go('staff');
    await press('Punëtor i ri');
    await type('Emri dhe mbiemri', 'Prova Punëtori');
    await type('Përdoruesi', worker);
    await type('Fjalëkalimi fillestar', 'nisja-1-2-3');
    Future<void> check(String label) async {
      final f = find.byWidgetPredicate((w) => w is Check && w.label == label);
      await see(f);
      await tap(f.hitTestable());
    }

    await check('Arkëtar');
    await check('Të gjitha');
    await check('Shet me borxh');
    await check('Sheh stokun dhe lëvizjet');
    await shot('25-punetori');
    await press('Ruaj');
    await confirm('U ruajt.');
    final w = (await rows('/staff')).firstWhere((u) => u.s('username') == worker);
    expect(w.ss('denied'), ['pos.credit']);
    expect(w.ss('granted'), ['stock.view']);
    await tab('Rolet');
    await press('Rol i ri');
    await type('Emri i rolit', 'Prova Rol');
    await check('Kryen shitje në arkë');
    await press('Ruaj');
    await confirm('Roli u ruajt.');
    step('punëtori me rol, një privilegj i shtuar dhe një i hequr');

    await go('audit');
    for (final x in ['Anuloi shitjen #${card.i('number')}', 'Çmimi i «$tea»: 2,35 € → 2,55 €', 'Shpenzim Rryma', 'Inventar: 1']) {
      expect((await rows('/audit')).any((a) => a.s('summary').contains(x)), isTrue, reason: x);
    }
    await wait(find.textContaining('Regjistroi punëtorin Prova Punëtori'));
    step('historia: kush anuloi, kush ndryshoi çmimin, stokun, shpenzimin');

    await go('products');
    await type('Emri ose barkodi', 'prova çaj');
    await tap(find.text(tea).hitTestable());
    await press('Fshi');
    await press('Fshi produktin');
    await confirm('Produkti u fshi.');
    step('fshirja e produktit');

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

    if (find.text('Menyja').evaluate().isNotEmpty && find.byTooltip('Mbyll').evaluate().isNotEmpty) await tap(find.byTooltip('Mbyll'));
    await tap(find.byTooltip('Dil'));
    await type('Përdoruesi', worker);
    await type('Fjalëkalimi', 'nisja-1-2-3');
    await press('Kyçu');
    await wait(find.text('Zgjidhni fjalëkalimin tuaj'));
    await type('Fjalëkalimi aktual', 'nisja-1-2-3');
    await type('Fjalëkalimi i ri', '12345678');
    await type('Përsërite', '12345678');
    await press('Ndrysho fjalëkalimin');
    await wait(find.textContaining('gjendet lehtë'));
    await type('Fjalëkalimi i ri', 'dielli mbi mal');
    await type('Përsërite', 'dielli mbi mal');
    await press('Ndrysho fjalëkalimin');
    await wait(find.textContaining('Mirë se erdhe'));
    expect(session.can('pos.credit'), isFalse);
    expect(session.can('stock.view'), isTrue);
    step('punëtori i ri: fjalëkalimi i vet dhe privilegjet e caktuara');
    await wire.cut();
  }, timeout: const Timeout(Duration(minutes: 15)));
}


extension on Finder {
  Finder or(Finder o) => find.byElementPredicate((e) => evaluate().contains(e) || o.evaluate().contains(e));
}

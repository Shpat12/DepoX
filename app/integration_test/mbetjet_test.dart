// Butonat dhe fushat që provat e tjera nuk i prekin: cilësimet, filtrat, porositë, katalogu, rolet, zbritja me përqindje, kthimi pa stok.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/dates.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/files.dart';
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';

import 'drive.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('mbetjet', (t) async {
    final d = Drive(t), wire = Wire(), saved = <String, Uint8List>{};
    saveDoc = (n, b) async => saved[n] = b;
    Future<List<J>> rows(String path) async => J.list(await api.call(path));
    Future<J> product(String n) async => (await rows('/products?storeId=${session.store.s('id')}')).firstWhere((p) => p.s('name') == n);
    Finder panel(String title) => find.byWidgetPredicate((w) => w is Panel && (w.title ?? '').startsWith(title));
    Finder within(Finder a, Finder f) => find.descendant(of: a, matching: f);
    Finder starts(String s) => find.byWidgetPredicate((w) => w is Btn && w.label.startsWith(s));
    await wire.plug();
    await d.start('127.0.0.1:${wire.port}', 'mbetjet');
    await d.login('pronari', 'demo1234');
    await d.ready();

    // Titulli ndërtohet vetëm kur shihet.
    Future<void> top() async {
      await t.drag(find.descendant(of: find.byType(PageBody), matching: find.byType(Scrollable)).first, const Offset(0, 3000), warnIfMissed: false);
      await d.tick(400);
    }

    late J cut;
    final failed = <String>[];
    // Pjesët janë të pavarura: një gabim nuk i fsheh të tjerat.
    Future<void> part(String name, Future<void> Function() run) async {
      try {
        await run();
      } catch (e, st) {
        failed.add('$name: $e');
        debugPrint('✗ $name: $e\n$st');
        await d.shot('gabim-${failed.length}');
        while (find.byType(Dialog).evaluate().isNotEmpty) {
          await d.shut();
        }
      }
    }

    await part('Cilësimet', () async {
      await d.go('settings');
      await d.type('TVSH e parazgjedhur %', '8');
      await d.type('Lajmëro skadencën (ditë para)', '30');
      await d.type('Teksti në fund të faturës', 'Mirupafshim nga prova');
      await d.tap(within(panel('Biznesi'), find.widgetWithText(Btn, 'Ruaj')));
      await d.said('Cilësimet u ruajtën.');
      final b = J.of(await api.call('/auth/me')).j('business');
      expect((b.n('defaultVat'), b.i('expiryAlertDays'), b.s('receiptFooter')), (8, 30, 'Mirupafshim nga prova'));
      await d.check('Biznesi është deklarues i TVSH-së');
      await d.tap(within(panel('Biznesi'), find.widgetWithText(Btn, 'Ruaj')));
      await d.until(() => !session.business.b('vatRegistered'), 'TVSH-ja nuk u fik');
      await d.check('Biznesi është deklarues i TVSH-së');
      await d.tap(within(panel('Biznesi'), find.widgetWithText(Btn, 'Ruaj')));
      await d.until(() => session.business.b('vatRegistered'), 'TVSH-ja nuk u ndez');
      await d.choose('Pamja', 'E errët');
      await d.shot('b1-erret');
      await d.choose('Pamja', 'E çelët');
      await d.choose('Etiketat e peshores përmbajnë', 'Çmimin (cent)');
      expect(local.get('scaleMode'), 'price');
      await d.choose('Etiketat e peshores përmbajnë', 'Peshën (gram)');
      await d.choose('Kyçet pas', '10 min');
      // Pika dhe arka: emri, arka e dytë, mbyllja e saj.
      await d.tap(within(panel('Pikat e shitjes'), find.text('Market Demo')).first);
      await d.type('Emri', 'Market Qendra');
      await d.press('Ruaj');
      await d.see(find.text('Market Qendra'));
      await d.press('Arkë e re');
      await d.type('Emri', 'Arka 2');
      await d.press('Ruaj');
      await d.see(find.text('Arka 2'));
      await d.press('Ndërro arkën e kësaj pajisjeje');
      await d.go('pos');
      await d.wait(find.text('Zgjidhni arkën e kësaj pajisjeje'));
      await d.tap(starts('Arka 2'));
      await d.wait(find.text('Hap arkën'));
      await d.go('settings');
      await d.tap(find.text('Arka 2'));
      await d.check('Arka është aktive');
      await d.press('Ruaj');
      await d.see(find.text('Joaktive'));
      await d.go('pos'); // arka e mbyllur lihet, dhe e vetmja që mbetet zgjidhet vetë
      await d.wait(find.byKey(const ValueKey('f:Skano ose kërko produkt')));
      d.step('cilësimet: TVSH, skadenca, fundi i faturës, pamja, pika, arkat');
    });

    await part('Produktet', () async {
      await d.go('products');
      await d.press('Produkt i ri');
      await d.type('Emri', 'Mollë prove');
      expect(t.widget<Txt>(find.byWidgetPredicate((w) => w is Txt && w.label == 'TVSH %')).c.text, '8');
      await d.choose('Kategoria', '+ Kategori e re');
      await d.type('Emri i kategorisë', 'Fruta prove');
      await d.choose('Njësia', 'kg');
      await d.type('Çmimi i shitjes', '2');
      await d.type('Kodi i peshores', '77');
      await d.check('Shfaqe te butonat e shpejtë në arkë (për bukë, perime etj.)');
      await d.press('Ruaj');
      await d.said('Produkti u shtua');
      expect(((await product('Mollë prove')).s('category'), (await product('Mollë prove')).b('quick')), ('Fruta prove', true));
      await d.press('Kategoritë');
      Finder cat(String name) => within(find.byType(Dialog).last, find.text(name)); // e njëjta fjalë është edhe te lista prapa
      Finder rowOf(String name) => find.ancestor(of: cat(name), matching: find.byType(Row)).first;
      await d.see(cat('Fruta prove'));
      await d.tap(within(rowOf('Fruta prove'), find.widgetWithText(Btn, 'Riemërto')));
      await d.type('Emri i ri për «Fruta prove»', 'Fruta të reja');
      await d.tap(find.widgetWithText(Btn, 'Riemërto').first);
      await d.see(cat('Fruta të reja'));
      await d.tap(within(rowOf('Fruta të reja'), find.widgetWithText(Btn, 'Fshi')));
      await d.tap(find.widgetWithText(Btn, 'Fshi').last);
      await d.wait(cat('Fruta të reja'), gone: true);
      await d.shut();
      expect((await product('Mollë prove')).sn('category'), isNull);
      d.step('produkti me peshë, kategoria e re, riemërtimi dhe fshirja');
    });

    await part('Arka: zbritja me përqindje', () async {
      await d.go('pos');
      await d.wait(find.text('Mollë prove'));
      await d.scan('5449000000439');
      if (find.byTooltip('Zbritje').evaluate().isEmpty) await d.tap(find.textContaining('Shporta (')); // në telefon
      await d.tap(find.byTooltip('Zbritje'));
      await d.type('Përqindja', '101');
      await d.press('Zbato');
      await d.said('100');
      await d.type('Përqindja', '7,5');
      await d.press('Zbato');
      await d.wait(find.text('1,57 €'));
      await d.press('Kartelë');
      await d.press('U pagua');
      await d.wait(find.byType(Dialog), gone: true);
      await d.tick(700);
      cut = J.of(await api.call('/sales')).l('rows').first;
      expect((cut.n('total'), cut.n('discount')), (1.57, .13));
      d.step('zbritja 7,5 për qind e rrumbullakuar në cent');
    });

    await part('Shitjet: filtrat, faqet, kthimi pa stok', () async {
      await d.go('sales');
      await d.tap(find.text('Ky muaj'));
      await d.see(find.text('Më të vjetra'));
      await d.press('Më të vjetra');
      await d.see(find.text('Më të reja'));
      await d.press('Më të reja');
      await d.go('pos');
      await d.go('sales'); // hapet te «Sot»
      for (final (label, item, path) in [('Pagesa', 'Kartelë', 'method=card'), ('Statusi', 'Të anuluara', 'method=card&status=voided'), ('Statusi', 'Çdo status', 'method=card')]) {
        await d.choose(label, item);
        final n = J.of(await api.call('/sales?from=${today()}&to=${today()}&$path')).j('totals').i('count');
        await top();
        await d.wait(find.textContaining('$n shitje, '));
      }
      await d.choose('Pagesa', 'Çdo pagesë');
      await d.choose('Nga ora', 'Nga ora 1:00');
      await d.choose('Deri në orën', 'Deri në 21:00');
      final early = J.of(await api.call('/sales?from=${today()}&to=${today()}&fromHour=1&toHour=21')).j('totals').i('count');
      await top();
      await d.wait(find.textContaining('$early shitje, '));
      await d.go('pos');
      await d.go('sales');
      final had = (await product('Coca-Cola 1.5L')).n('qty');
      await d.tap(find.text('#${cut.i('number')}'));
      await d.press('Kthim malli');
      await d.press('Krejt');
      await d.choose('Paratë kthehen', 'Në kartelë');
      await d.type('Arsyeja', 'e thyer');
      await d.check('Malli është i mirë dhe kthehet në stok');
      await d.tap(starts('Kthe 1,57'));
      await d.said('Kthimi u regjistrua');
      await d.shut();
      expect((await product('Coca-Cola 1.5L')).n('qty'), had);
      d.step('filtrat, faqet, dhe kthimi në kartelë pa e futur mallin në stok');
    });

    await part('Furnizimi', () async {
      await d.go('supply');
      await d.press('Prano mall');
      await d.choose('Distributori', 'Distributori Qendror');
      await d.search('coca');
      await d.type('Çmimi i blerjes: Coca-Cola 1.5L', '1,2');
      await d.type('Sasia: Coca-Cola 1.5L', '10');
      await d.type('Paguhet tani', '5');
      await d.choose('Mënyra e pagesës', 'Bankë');
      await d.tap(starts('Prano, 12,00'));
      await d.said('Malli u fut në stok');
      expect((await rows('/supply/purchases?from=${today()}&to=${today()}')).first.n('paid'), 5);
      await d.tab('Çfarë duhet porositur');
      await d.choose('Ditët', '30 ditë');
      await d.tick(700);
      await d.choose('Distributori', 'Distributori Qendror').onError((_, _) {}); // vetëm kur ka produkte pa distributor
      await d.tap(starts('Krijo porosi').first);
      await d.said('Porosia u krijua');
      final order = (await rows('/supply/orders')).first;
      await d.see(find.text('#${order.i('number')}'));
      await d.tap(find.text('#${order.i('number')}'));
      await d.press('Dërgo tekstin');
      await d.said('Teksti i porosisë u kopjua');
      await d.press('Anulo porosinë');
      await d.tap(find.widgetWithText(Btn, 'Anulo porosinë').last);
      await d.said('Porosia u anulua');
      await d.wait(find.byType(Dialog), gone: true);
      expect((await rows('/supply/orders')).first.s('status'), 'cancelled');
      await d.tab('Distributorët dhe borxhet');
      await d.tap(find.text('Distributori Qendror'));
      await d.tab('Katalogu');
      await d.tap(find.text('Coca-Cola 1.5L').last);
      await d.type('Çmimi nga Distributori Qendror', '1,1');
      await d.press('Ruaj');
      await d.tick(600);
      Future<List<J>> catalog() async => J.of(await api.call('/supply/suppliers/${(await rows('/supply/suppliers')).firstWhere((s) => s.s('name') == 'Distributori Qendror').s('id')}')).l('catalog');
      expect((await catalog()).firstWhere((c) => c.s('name') == 'Coca-Cola 1.5L').n('price'), 1.1);
      await d.tap(find.text('Coca-Cola 1.5L').last);
      await d.press('Hiq nga katalogu');
      await d.tick(800);
      expect((await catalog()).where((c) => c.s('name') == 'Coca-Cola 1.5L'), isEmpty);
      await d.shut();
      d.step('pranimi me pagesë të pjesshme, porosia e anuluar, çmimi dhe heqja nga katalogu');
    });

    await part('Stoku', () async {
      await d.go('stock');
      await d.choose('Filtri', 'Zero');
      await d.choose('Filtri', 'Të gjitha');
      await d.tab('Lëvizjet');
      await d.search('coca');
      await d.press('Hiq filtrin');
      await d.go('home');
      await d.go('stock');
      await d.tab('Skadencat');
      await d.choose('Afati', 'Brenda 90 ditësh');
      final expiring = (await rows('/stock/expiring?storeId=${session.store.s('id')}&days=90')).length;
      await d.tap(find.widgetWithText(Btn, 'Hiqe nga stoku').first);
      await d.press('Ruaj');
      await d.said('Stoku u korrigjua');
      await d.until(() => find.widgetWithText(Btn, 'Hiqe nga stoku').evaluate().length == expiring - 1, 'Malli i hequr mbeti te skadencat');
      await d.tab('Inventarizimi');
      await d.search('coca');
      await d.press('Fillo nga e para');
      await d.tap(find.widgetWithText(Btn, 'Fillo nga e para').last);
      await d.see(find.text('Asnjë produkt i numëruar ende.'));
      d.step('stoku: filtrat, malli i skaduar hiqet nga lista, numërimi nga e para');
    });

    await part('Financat dhe raportet', () async {
      await d.go('finance');
      await d.press('Shpenzim i ri');
      await d.choose('Lloji', 'Lloj i ri…');
      await d.type('Emri i llojit', 'Pastrimi');
      await d.type('Shuma', '12,5');
      await d.press('Ruaj');
      await d.said('Shpenzimi u regjistrua');
      await d.see(find.text('Pastrimi'));
      await d.go('home');
      await d.go('finance');
      await d.tap(within(panel('Shpenzimet që përsëriten'), find.widgetWithText(Btn, 'Shto')));
      await d.choose('Lloji', 'Internet/Telefon');
      await d.type('Shuma', '20');
      await d.choose('Sa shpesh', 'Çdo 3 muaj');
      await d.press('Ruaj');
      await d.see(find.widgetWithText(Btn, 'U pagua'));
      await d.press('U pagua');
      await d.press('Kaloje këtë herë');
      await d.said('u kalua pa pagesë');
      final rule = (await rows('/expenses/recurring')).single;
      expect((rule.i('every'), DateTime.parse(rule.s('due')).difference(DateTime.now()).inDays > 80), (3, true));
      await d.go('reports');
      await d.press('Skedari për kontabilistin (Excel)');
      await d.until(() => saved.keys.any((k) => k.startsWith('kontabilisti')), 'Skedari nuk u ruajt');
      await d.go('home');
      await d.go('reports');
      await d.tab('Malli që nuk lëviz');
      await d.choose('Ditët', '14 ditësh');
      d.step('shpenzimi me lloj të ri, kapërcimi i një muaji, skedari i kontabilistit');
    });

    await part('Rolet dhe punëtorët', () async {
      await d.go('staff');
      await d.tab('Rolet');
      await d.press('Rol i ri');
      await d.type('Emri i rolit', 'Rol prove');
      await d.check('Kryen shitje në arkë');
      await d.press('Ruaj');
      await d.see(find.text('Rol prove'));
      await d.tap(find.text('Rol prove'));
      await d.check('Shet me borxh');
      await d.press('Ruaj');
      await d.said('Roli u ruajt.');
      expect((await rows('/staff/roles')).firstWhere((r) => r.s('name') == 'Rol prove').ss('permissions'), unorderedEquals(['pos.sell', 'pos.credit']));
      await d.tap(find.text('Rol prove'));
      await d.press('Fshi rolin');
      await d.tap(find.widgetWithText(Btn, 'Fshi').last);
      await d.wait(find.text('Rol prove'), gone: true);
      await d.tab('Llogaritë');
      await d.tap(find.text('Blerim Gashi'));
      await d.check('Llogaria është aktive');
      await d.press('Ruaj');
      await d.see(find.text('Joaktiv'));
      await d.tab('Orët dhe rrogat');
      await d.tap(find.text('Arta Krasniqi'));
      await d.press('Shkruaj rrogën');
      await d.choose('Paguhet', 'Për orë');
      await d.type('Shuma në orë', '3');
      await d.press('Ruaj');
      await d.see(find.textContaining('× 3,00 €'));
      await d.shut();
      d.step('roli ndryshohet dhe fshihet, llogaria mbyllet, rroga për orë');
    });

    await part('Importi: shembulli, «1.250», rreshti jashtë', () async {
      await d.go('products');
      await d.press('Importo');
      await d.press('Ruaj shembullin');
      await d.until(() => saved.containsKey('produktet-shembull.csv'), 'Shembulli nuk u ruajt');
      pickDoc = (_) async => (name: 'x.csv', bytes: utf8.encode('Emri;Çmimi\nVaj prove;1.250\nSheqer prove;2.100\nMiell prove;abc\n'));
      await d.press('Zgjidh skedarin');
      await d.choose('Sa është «1.250» në këtë skedar?', 'Një presje njëzet e pesë');
      await d.press('Rregullo');
      await d.press('Lëre jashtë');
      await d.press('Importo 2 produkte');
      await d.said('2 të reja');
      expect((await product('Vaj prove')).n('salePrice'), 1.25);
      d.step('importi: shembulli, kuptimi i pikës, rreshti i lënë jashtë');
    });

    expect(failed, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 9)));
}

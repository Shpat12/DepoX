// 1.9.0: fatura tatimore, biznesi i ri në arkë, fatura e muajit, profatura, të papaguarat, lista e stokut.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/dates.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/message.dart';
import 'package:marketetos/core/money.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/core/table.dart';
import 'package:marketetos/files.dart';
import 'package:marketetos/main.dart' show printer;
import 'package:marketetos/pages/business.dart';
import 'package:marketetos/pages/hours.dart' show monthName;
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart';

import 'drive.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('fatura', (t) async {
    final d = Drive(t), wire = Wire(), opened = <Uri>[], saved = <String, Uint8List>{}, printed = <String>[], year = DateTime.now().year;
    openLink = (u) async {
      opened.add(u);
      return true;
    };
    saveDoc = (n, b) async => saved[n] = b;
    shareFile = (_, n, b) async => saved['ndarë:$n'] = b;
    Future<List<J>> rows(String path) async => J.list(await api.call(path));
    Future<J> firm(String name) async => (await rows('/customers')).firstWhere((c) => c.s('name') == name);
    Future<void> online(String why) => d.until(() => api.online.value && !offline.waiting(session.businessId), why, s: 40);
    Finder within(Finder a, Finder f) => find.descendant(of: a, matching: f);
    bool phone() => find.textContaining('Shporta (').evaluate().isNotEmpty;
    Future<void> basket() async {
      if (phone()) await d.tap(find.textContaining('Shporta ('));
    }

    // Në telefon shporta e hapur e mbulon fushën e skanimit, prandaj mbyllet para skanimit tjetër.
    Future<void> closeBasket() async {
      if (find.byTooltip('Mbyll shportën').evaluate().isNotEmpty) await d.tap(find.byTooltip('Mbyll shportën'));
    }

    Future<void> scan(String c) async {
      await closeBasket();
      await d.scan(c);
    }

    Future<void> buyer(String what) => d.type('Kërko me emër ose NUI', what);
    Future<J> lastSale() async => J.of(await api.call('/sales/${J.of(await api.call('/sales?from=${today()}&to=${today()}')).l('rows').first.s('id')}'));

    await wire.plug();
    await d.start('127.0.0.1:${wire.port}', 'fatura');
    printer.direct = (p, layout, name) {
      printed.add(name);
      return true;
    };
    printer.printers = () async => [const Printer(url: 'a4', name: 'A4'), const Printer(url: 'kupon', name: 'Kuponët', isDefault: true)];

    /* ── Arkëtari: marketi ende nuk i ka të dhënat ── */
    await d.login('arketari', 'demo1234');
    await d.ready();
    await d.go('pos');
    await d.until(() => ['Hap arkën', 'Skanoni produktin e parë.'].any((x) => find.text(x).evaluate().isNotEmpty) || phone(), 'Arka nuk u hap');
    if (find.text('Hap arkën').evaluate().isNotEmpty) await d.press('Hap arkën');
    await scan('2*5449000000439');
    await basket();
    await d.press('Faturë për biznes');
    await buyer('kafe bora');
    await d.said('Asnjë biznes me');
    await d.shot('f01-kerkimi');
    await d.press('Biznes i ri');
    expect(find.text('kafe bora'), findsWidgets); // çka u shkrua te kërkimi
    await d.type('Emri i biznesit', 'Kafe Bora SH.P.K.');
    await d.press('Ruaj dhe vazhdo');
    await d.said('Plotësojeni');
    await d.type('NUI / Nr. fiskal', '12345');
    await d.type('Adresa', 'Rr. Shembull 25, Prizren');
    await d.press('Ruaj dhe vazhdo');
    await d.said('NUI ka 9 shifra');
    await d.type('NUI / Nr. fiskal', '81 111 1111');
    await d.type('Nr. i TVSH-së', '9');
    await d.press('Ruaj dhe vazhdo');
    await d.said('Numri i TVSH-së ka 9 shifra');
    await d.type('Nr. i TVSH-së', '331111111');
    await d.shot('f02-biznes-i-ri');
    await d.press('Ruaj dhe vazhdo');
    await d.said('Te Cilësimet mungon për faturë');
    await d.press('Lësho faturën');
    await d.said('mungon');
    expect(find.textContaining('3,40 €'), findsWidgets); // shporta nuk humbi
    await d.shot('f03-mungon');
    await d.press('Anulo');
    await d.tap(find.byTooltip('Zbraz shportën'));
    await closeBasket();
    d.step('biznesi i ri në arkë, me gabimet; pa të dhënat e marketit fatura nuk premtohet');

    /* ── Pronari i plotëson cilësimet ── */
    await d.tap(find.byTooltip('Dil'));
    await d.login('pronari', 'demo1234');
    await d.ready();
    await d.go('settings');
    final biz = find.byWidgetPredicate((w) => w is Panel && w.title == 'Biznesi'), tax = find.byWidgetPredicate((w) => w is Panel && w.title == 'Fatura tatimore');
    await d.see(biz);
    await d.type('Nr. fiskal (NUI)', '810000000');
    await d.tap(within(biz, find.widgetWithText(Btn, 'Ruaj')));
    await d.said('Cilësimet u ruajtën.');
    await d.type('Emri i tatimpaguesit', 'Market Demo SH.P.K.');
    await d.type('Nr. i TVSH-së', '123');
    await d.tap(within(tax, find.widgetWithText(Btn, 'Ruaj')));
    await d.said('Numri i TVSH-së ka 9 shifra');
    await d.type('Nr. i TVSH-së', '330000000');
    await d.type('Banka', 'Banka Shembull');
    await d.type('Nr. i llogarisë', '0000 0000 0000 0000');
    await d.tap(within(tax, find.widgetWithText(Btn, 'Ruaj')));
    await d.until(() => session.business.s('vatNumber') == '330000000', 'Të dhënat e faturës nuk u ruajtën');
    await d.see(tax);
    await d.shot('f04-cilesimet');
    d.step('cilësimet e faturës');

    /* ── Fatura me cash, printeri A4 mungon ── */
    await d.go('pos');
    await d.tick(1500);
    await scan('2*5449000000439');
    await basket();
    await d.press('Faturë për biznes');
    await buyer('811111111');
    await d.tap(find.text('Kafe Bora SH.P.K.'));
    await d.wait(find.text('Si paguan?'));
    await d.type('Klienti dha', '3');
    await d.press('Lësho faturën');
    await d.said('më e vogël se totali');
    await d.type('Klienti dha', '5');
    await d.said('1,60 €');
    await d.shot('f05-fatura');
    await d.press('Lësho faturën');
    await d.said('Kusuri 1,60 €');
    await d.said('Fatura $year-00001');
    await basket();
    await d.shot('f06-u-leshua');
    var s = await lastSale();
    expect((s.s('doc'), s.l('coupons').length, s.l('invoices').single.s('number')), ('invoice', 0, '$year-00001'));
    await d.press('Printo A4');
    await d.said('Zgjidhni printerin A4');
    expect(printed, isEmpty); // kurrë te printeri i kuponëve
    await d.press('Shiko faturën');
    await d.wait(find.text('FATURË TATIMORE'));
    await d.shot('f07-dokumenti');
    await d.press('Ruaj PDF');
    await d.until(() => saved.containsKey('Fatura-$year-00001.pdf'), 'PDF-ja nuk u ruajt');
    expect(utf8.decode(saved['Fatura-$year-00001.pdf']!.sublist(0, 4)), '%PDF');
    await d.shut();
    local.set('a4Printer', 'a4');
    await d.press('Printo A4');
    await d.until(() => printed.length == 1, 'Fatura nuk u printua');
    expect(printed.single, 'Fatura-$year-00001.pdf');
    d.step('fatura me cash: pa kupon, me numër, PDF dhe A4');

    /* ── Mbi 300 € nuk pranohet cash ── */
    await scan('200*5449000000439');
    await basket();
    await d.press('Faturë për biznes');
    await d.press('Po, vazhdo');
    await buyer('kafe bora');
    await d.tap(find.text('Kafe Bora SH.P.K.'));
    await d.said('Mbi 300 €');
    expect((d.button('Cash').evaluate().last.widget as Btn).onTap, isNull);
    await d.shot('f08-mbi-300');
    await d.said('paguan tani'); // e krijoi arkëtari: limiti 0
    await d.press('Anulo');
    await d.tap(find.byTooltip('Zbraz shportën'));
    await closeBasket();
    d.step('mbi 300 € pa cash; biznesi nga arka paguan tani');

    /* ── Te «Bizneset»: limiti, NUI i dyfishtë, biznes i ri ── */
    await d.go('customers');
    await d.tab('Bizneset');
    await d.wait(find.text('Kafe Bora SH.P.K.'));
    await d.press('Biznes i ri');
    await d.type('Emri i biznesit', 'Restorant Dielli SH.P.K.');
    await d.type('NUI / Nr. fiskal', '811111111');
    await d.type('Adresa', 'Rr. Shembull 7, Prizren');
    await d.press('Ruaj');
    await d.said('e ka tashmë këtë NUI');
    await d.type('NUI / Nr. fiskal', '812222222');
    await d.type('Telefoni', '044 123 456');
    await d.press('Ruaj');
    await d.said('U ruajt.');
    await d.tap(find.text('Kafe Bora SH.P.K.'));
    await d.press('Ndrysho të dhënat');
    await d.type('Limiti i borxhit', '1000');
    await d.type('Telefoni', '044 000 111');
    await d.press('Ruaj');
    await d.until(() => find.textContaining('Limiti 1.000,00 €').evaluate().isNotEmpty, 'Limiti nuk u ruajt');
    await d.shut();
    d.step('bizneset: krijohen e ndryshohen në vendin e tyre');

    /* ── Fatura e muajit, dhe një pa internet ── */
    await d.go('pos');
    await d.tick(1500);
    Future<void> month(String code, {bool cut = false}) async {
      await scan(code);
      await basket();
      await d.press('Faturë për biznes');
      await buyer('dielli');
      await d.tap(find.text('Restorant Dielli SH.P.K.'));
      await d.press('E muajit');
      if (!cut) await d.said('Me këtë bëhet');
      await d.shot('f09-e-muajit');
      await d.press('Shto dhe printo');
    }

    await month('10*3830001000011');
    await d.said('Fletëdërgesa D-$year-00001');
    await d.until(() => printed.last == 'Fletedergesa-D-$year-00001.pdf', 'Fletëdërgesa nuk u printua');
    await wire.cut();
    await month('4*5449000000439', cut: true);
    await basket();
    await d.said('Numri vjen kur të kthehet interneti');
    await d.shot('f10-pa-internet');
    // Biznes krejt i ri, pa internet, dhe fatura e tij.
    await scan('5449000000439');
    await basket();
    await d.press('Faturë për biznes');
    await buyer('813333333');
    await d.press('Biznes i ri');
    await d.type('Emri i biznesit', 'Hotel Shembull');
    await d.type('Adresa', 'Rr. H 3');
    await d.press('Ruaj dhe vazhdo');
    await d.wait(find.text('Si paguan?'));
    await d.press('Vetëm lësho');
    await basket();
    await d.said('Numri vjen kur të kthehet interneti');
    await closeBasket();
    await wire.plug();
    await online('Shitjet pa internet nuk u dërguan');
    expect((await rows('/customers')).where((c) => c.s('name') == 'Hotel Shembull').single.s('taxNumber'), '813333333');
    s = await lastSale();
    expect((s.s('customer'), s.l('invoices').single.s('number'), s.b('offline')), ('Hotel Shembull', '$year-00002', true));
    d.step('fatura e muajit me fletëdërgesë; pa internet edhe biznesi i ri');

    /* ── Lëshimi i muajit ── */
    await d.go('customers');
    await d.tab('Bizneset');
    await d.press('Faturat e muajit');
    await d.wait(find.textContaining('2 blerje'));
    await d.shot('f11-presin');
    await d.press('Lësho');
    if (DateTime.now().day < DateTime(year, DateTime.now().month + 1, 0).day) {
      await d.said('Muaji nuk ka mbaruar');
      await d.press('Po, lëshoje tani');
    }
    await d.wait(find.text('FATURË TATIMORE'));
    await d.said('$year-00003');
    expect(find.textContaining('D-$year-00002'), findsWidgets);
    await d.shot('f12-fatura-e-muajit');
    await d.press('Dërgo').catchError((_) {}, test: (_) => find.widgetWithText(Btn, 'Dërgo').evaluate().isEmpty);
    await d.shut();
    await d.wait(find.text('Asnjë biznes nuk pret faturë.'));
    await d.shut();
    d.step('fatura e muajit');

    /* ── Kartela, kujtesa, pagesa ── */
    await d.tap(find.text('Restorant Dielli SH.P.K.'));
    await d.wait(find.text('$year-00003'));
    await d.shot('f13-kartela');
    final owed = (await firm('Restorant Dielli SH.P.K.')).n('balance');
    expect(owed, closeTo(10 * 1.19 + 4 * 1.70, .001));
    await d.press('Kujto borxhin');
    expect(t.widget<TextField>(find.byKey(const ValueKey('f:Mesazhi'))).controller!.text, allOf(contains('$year-00003'), contains('Banka Shembull, llogaria 0000')));
    await d.press('WhatsApp');
    expect(opened.last.host, 'wa.me');
    await d.press('Regjistro pagesën');
    await d.choose('Për cilën faturë', '$year-00003, mbetur ${money(owed)}');
    await d.type('Shuma', '50');
    await d.press('Regjistro pagesën');
    await d.said('Shuma duhet të jetë deri');
    await d.type('Shuma', '8,70');
    await d.choose('Mënyra', 'Bankë');
    await d.press('Regjistro pagesën');
    await d.said('Pagesa u regjistrua');
    await d.wait(find.text('mbetur 10,00 €'));
    await d.shot('f14-pjese');
    d.step('kujtesa me numrat e faturave, pagesa e pjesshme');

    /* ── Përsërite blerjen ── */
    await d.press('Përsërite blerjen e fundit');
    await d.wait(find.text('6,80 €')); // 4 × 1,70
    await basket();
    await d.shot('f15-perserite');
    await d.press('Faturë për biznes');
    await d.wait(find.textContaining('Restorant Dielli')); // blerësi është zgjedhur tashmë
    /* ── Profatura ── */
    await d.press('Profaturë');
    await d.shot('f16-profatura');
    await d.press('Ruaj dhe printo');
    await d.until(() => printed.last == 'Profatura-P-$year-00001.pdf', 'Profatura nuk u printua');
    await closeBasket();
    final stock = (await rows('/products?storeId=${session.store.s('id')}')).firstWhere((p) => p.s('name') == 'Coca-Cola 1.5L');
    // Çmimi rritet ndërkohë: pronari zgjedh atë të profaturës, dhe katalogu nuk e ndryshon më.
    await api.call('/products/${stock.s('id')}', method: 'PUT', body: {...stock.m, 'salePrice': 2.0});
    await d.go('home');
    await d.go('pos');
    await d.tick(1500);
    await basket();
    await d.press('Faturë për biznes');
    await buyer('dielli');
    await d.tap(find.text('Restorant Dielli SH.P.K.'));
    await d.shot('f17-shporta-bosh');
    await d.tap(find.textContaining('Hap profaturën P-$year-00001'));
    await d.said('Çmimi ka ndryshuar');
    await d.press('Çmimi i profaturës');
    await d.wait(find.text('6,80 €'));
    await scan('5449000000439'); // edhe një: me çmimin e profaturës
    await d.wait(find.text('8,50 €'));
    await basket();
    await d.press('Faturë për biznes');
    await d.press('Kartelë');
    await d.press('Vetëm lësho');
    await d.said('$year-00004');
    expect((await lastSale()).n('total'), 8.5);
    await closeBasket();
    expect(J.of(await api.call('/pos/buyers/${(await firm('Restorant Dielli SH.P.K.')).s('id')}')).l('proformas'), isEmpty);
    d.step('përsëritja dhe profatura me çmimin e ofruar');

    /* ── Pagesa para mallit ── */
    await scan('3*3830001000011');
    await basket();
    await d.press('Faturë për biznes');
    await buyer('dielli');
    await d.tap(find.text('Restorant Dielli SH.P.K.'));
    await d.press('Profaturë');
    await d.press('Vetëm ruaj');
    await d.wait(find.text('PROFATURË'));
    await d.shot('f18-profatura-dok');
    await d.shut();
    await closeBasket();
    await d.go('customers');
    await d.tab('Bizneset');
    await d.tap(find.text('Restorant Dielli SH.P.K.'));
    await d.tab('Profaturat (2)');
    await d.tap(find.text('P-$year-00002'));
    await d.press('Erdhi pagesa');
    await d.type('Sa erdhi', '1');
    await d.said('mbetet borxh');
    await d.shot('f19-erdhi-pagesa');
    await d.press('Lësho faturën');
    await d.wait(find.text('FATURË TATIMORE'));
    await d.shut();
    await d.tab('Malli i dhënë (1)');
    await d.tap(find.text('Pa u marrë'));
    await d.shot('f20-pa-u-marre');
    await d.shut();
    await d.shut();
    // Blerësi vjen: e dorëzon arka.
    await d.go('pos');
    await d.tick(1500);
    await basket();
    await d.press('Faturë për biznes');
    await buyer('dielli');
    await d.tap(find.text('Restorant Dielli SH.P.K.'));
    await d.said('Ka për të marrë mallin e paguar');
    await d.shot('f20b-ne-arke');
    await d.press('Malli u mor');
    await d.said('Fletëdërgesa D-$year-00003');
    await d.wait(find.textContaining('Ka për të marrë'), gone: true);
    await d.shut();
    await closeBasket();
    d.step('pagesa para mallit: fatura atë ditë, malli me fletëdërgesë');

    /* ── Te «Shitjet»: kthimi me notë krediti, fatura pas shitjes ── */
    await d.go('sales');
    await d.choose('Statusi', 'Me faturë tatimore');
    await d.wait(find.text('$year-00001'));
    await d.shot('f21-shitjet');
    await d.tap(find.text('$year-00001'));
    await d.press('Kthim malli');
    await d.press('Krejt');
    await d.choose('Paratë kthehen', 'Në kartelë');
    await d.type('Arsyeja', 'I dëmtuar');
    await d.press('Kthe 3,40 €');
    await d.said('Kthimi u regjistrua');
    await d.wait(find.textContaining('Notë krediti $year-0000'));
    await d.shot('f22-nota');
    await d.tap(find.widgetWithText(Btn, 'Shiko').last);
    await d.wait(find.text('FATURË KORRIGJUESE, NOTË KREDITI'));
    await d.shot('f23-nota-dok');
    await d.shut();
    await d.shut();
    // Shitje e zakonshme; biznesi e kërkon faturën më vonë.
    await d.go('pos');
    await d.tick(1000);
    await scan('3830001000011');
    await basket();
    await d.press('Cash');
    await d.press('Përfundo');
    await d.said('u regjistrua');
    await closeBasket();
    await d.go('sales');
    await d.choose('Statusi', 'Çdo status');
    await d.tick(800);
    await d.tap(find.textContaining('#${(await lastSale()).i('number')}'));
    await d.press('Lësho faturë tatimore');
    await buyer('hotel');
    await d.tap(find.text('Hotel Shembull'));
    await d.wait(find.text('FATURË TATIMORE'));
    await d.shut();
    await d.shut();
    d.step('nota e kreditit dhe fatura pas shitjes');

    /* ── Cash mbi 300 €: borxhi, distributori, rroga ── */
    await d.go('pos');
    await d.tick(1000);
    await scan('160*5449000000439');
    await basket();
    await d.press('Faturë për biznes');
    await d.press('Po, vazhdo');
    await buyer('kafe bora');
    await d.tap(find.text('Kafe Bora SH.P.K.'));
    await d.press('Më vonë');
    await d.press('Vetëm lësho');
    await d.said('Fatura $year-');
    await closeBasket();
    await d.go('customers');
    await d.tab('Bizneset');
    await d.tap(find.text('Kafe Bora SH.P.K.'));
    await d.press('Regjistro pagesën');
    await d.press('Regjistro pagesën');
    await d.said('Mbi 300 €');
    await d.type('Shuma', '100');
    await d.press('Regjistro pagesën');
    await d.said('edhe kur paguajnë me pjesë');
    await d.press('Anulo');
    await d.shut();
    d.step('borxhi mbi 300 € nuk paguhet cash');

    /* ── Raportet: libri dhe lista e stokut ── */
    await d.go('reports');
    await d.press('Librat për EDI');
    await d.choose('Muaji', monthName(today()));
    await d.press('Libri i Shitjes');
    await d.until(() => saved.keys.any((k) => k.startsWith('Libri-i-Shitjes')), 'Libri nuk u ruajt');
    final book = readTables(saved.entries.firstWhere((e) => e.key.startsWith('Libri-i-Shitjes')).value).first.rows;
    expect(book.where((r) => r.length > 5 && '${r[4]}'.startsWith('81')).length, greaterThanOrEqualTo(7));
    await d.shut();
    await d.press('Lista e stokut');
    await d.shot('f24-stoku');
    await d.press('Ruaj Excel');
    await d.until(() => saved.keys.any((k) => k.startsWith('Stoku-')), 'Lista e stokut nuk u ruajt');
    final list = readTables(saved.entries.firstWhere((e) => e.key.startsWith('Stoku-')).value);
    expect(list.map((x) => x.name), containsAll(['Përmbledhje', 'Stoku']));
    await d.press('Blerjet mbi 500 €');
    await d.press('Ruaj Excel');
    await d.until(() => saved.keys.any((k) => k.startsWith('Blerjet-mbi-500')), 'Lista e blerjeve nuk u ruajt');
    d.step('libri me faturat, lista e stokut, blerjet mbi 500 €');

    /* ── Importi me NUI ── */
    pickDoc = (_) async => (name: 'bizneset.csv', bytes: Uint8List.fromList(utf8.encode('Emri;NUI;Adresa;Borxhi\nFurra Artizan;814444444;Rr. F;12,5\nGabim;99;Rr. G;0\nKafja;811111111;Rr. K;0\n')));
    await d.go('customers');
    await d.press('Importo');
    await d.press('Zgjidh skedarin');
    await d.said('1 hyjnë, 1 ekzistojnë dhe nuk preken, 1 me gabime');
    await d.shot('f25-importi');
    await d.press('Importo 1, borxhi 12,50 €');
    await d.press('Po, vazhdo');
    await d.said('Hynë 1');
    expect((await firm('Furra Artizan')).b('company'), isTrue);
    d.step('importi i bizneseve');

    await d.go('home');
    await d.tick(1200);
    await d.shot('f26-kryefaqja');
  }, timeout: const Timeout(Duration(minutes: 9)));
}

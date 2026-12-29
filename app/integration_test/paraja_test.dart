// 1.8.0: paratë e javës, shpenzimet që përsëriten, kthimi te distributori, 5 produktet e ditës, librat për EDI, raportet e reja.
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/dates.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/message.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/core/table.dart';
import 'package:marketetos/files.dart';
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';

import 'drive.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('paraja', (t) async {
    final d = Drive(t), wire = Wire(), opened = <Uri>[], saved = <String, Uint8List>{};
    openLink = (u) async {
      opened.add(u);
      return true;
    };
    saveDoc = (n, b) async => saved[n] = b;
    Future<List<J>> rows(String path) async => J.list(await api.call(path));
    Future<J> product(String n) async => (await rows('/products?storeId=${session.store.s('id')}')).firstWhere((p) => p.s('name') == n);
    Future<double> debt() async => (await rows('/supply/suppliers')).firstWhere((s) => s.s('name') == 'Distributori Qendror').n('debt');
    Finder panel(String title) => find.byWidgetPredicate((w) => w is Panel && (w.title ?? '').startsWith(title));
    Finder within(Finder a, Finder f) => find.descendant(of: a, matching: f);
    Future<void> online(String why) => d.until(() => api.online.value && !offline.waiting(session.businessId), why, s: 40);

    await wire.plug();
    await d.start('127.0.0.1:${wire.port}', 'paraja');
    await d.login('pronari', 'demo1234');
    await d.ready();

    /* ── Shpenzimet që përsëriten ── */
    await d.go('finance');
    await d.tap(within(panel('Shpenzimet që përsëriten'), find.widgetWithText(Btn, 'Shto')));
    await d.press('Ruaj');
    await d.said('Zgjidhni');
    await d.choose('Lloji', 'Qiraja');
    await d.type('Shuma', '300');
    await d.type('Data në muaj', '32');
    await d.press('Ruaj');
    await d.said('Data është nga 1 deri 31');
    await d.type('Data në muaj', '${DateTime.now().day}');
    await d.press('Ruaj');
    await d.said('U ruajt.');
    await d.wait(panel('Këtë javë duhen 300,00 €'));
    await d.shot('p1-financat');
    // E njëjta dy herë pyetet.
    await d.tap(within(panel('Shpenzimet që përsëriten'), find.widgetWithText(Btn, 'Shto')));
    await d.choose('Lloji', 'Qiraja');
    await d.type('Shuma', '300');
    await d.press('Ruaj');
    await d.said('përsëritet tashmë');
    await d.press('Anulo');
    await d.shut();
    d.step('shpenzimi që përsëritet, me gabimet');

    await d.go('home');
    await d.see(panel('Këtë javë duhen'));
    await d.shot('p2-kryefaqja');
    await d.tap(within(panel('Këtë javë duhen'), find.widgetWithText(Btn, 'Paguaj')));
    await d.wait(find.text('Po, u pagua'));
    await d.type('Shuma', '30');
    await d.press('Po, u pagua');
    await d.said('Zakonisht janë 300,00 €');
    await d.press('Anulo');
    await d.type('Shuma', '310');
    await wire.cut();
    await d.press('Po, u pagua');
    await d.said('Dërgohet kur të kthehet interneti');
    await d.tick(500);
    await wire.plug();
    await online('Pagesa nuk u dërgua');
    final paid = (await rows('/expenses?from=${today(-1)}&to=${today()}')).where((e) => e.s('category') == 'Qiraja').toList();
    expect(paid.length, 1);
    expect(paid.single.n('amount'), 310);
    final rule = (await rows('/expenses/recurring')).single;
    expect(rule.s('due').compareTo(today()) > 0, isTrue);
    d.step('«A u pagua?» pa internet, një herë e vetme');

    /* ── Kthimi te distributori ── */
    await d.go('supply');
    final coca = await product('Coca-Cola 1.5L'), before = await debt();
    await d.tab('Kthimet');
    await d.press('Kthe mall');
    await d.wait(find.text('Kthe mall te distributori'));
    await d.choose('Distributori', 'Distributori Qendror');
    await d.search('coca');
    await d.type('Sasia: Coca-Cola 1.5L', '9999');
    await d.press(find.byWidgetPredicate((w) => w is Btn && w.label.startsWith('Kthe, ')).evaluate().map((e) => (e.widget as Btn).label).last);
    await d.said('Stoku do të dalë nën zero');
    await d.press('Anulo');
    await d.type('Sasia: Coca-Cola 1.5L', '4');
    await d.type('Çmimi: Coca-Cola 1.5L', '1');
    await d.shot('p3-kthimi');
    await d.press('Kthe, 4,00 €');
    await d.said('borxhi u zbrit');
    expect((await product('Coca-Cola 1.5L')).n('qty'), coca.n('qty') - 4);
    expect(await debt(), closeTo(before - 4, .001));
    await d.wait(find.text('4,00 €'));
    await d.tap(find.text('Distributori Qendror'));
    await d.wait(find.textContaining('Kthimi #'));
    await d.shut();
    // Pa internet, me para në arkë.
    await d.press('Kthe mall');
    await d.choose('Distributori', 'Distributori Qendror');
    await d.search('coca');
    await d.type('Çmimi: Coca-Cola 1.5L', '2');
    await d.check('Merri të gjitha me para, mos i zbrit nga borxhi');
    await d.choose('Si i morët paratë', 'Bankë');
    await wire.cut();
    await d.press('Kthe, 2,00 €');
    await d.said('Dërgohet kur të kthehet interneti');
    final q = J.list(local.cached(session.uid, '/products?storeId=${session.store.s('id')}')!.data).firstWhere((p) => p.s('name') == 'Coca-Cola 1.5L').n('qty');
    expect(q, coca.n('qty') - 5);
    await wire.plug();
    await online('Kthimi nuk u dërgua');
    expect((await product('Coca-Cola 1.5L')).n('qty'), coca.n('qty') - 5);
    expect(await debt(), closeTo(before - 4, .001));
    d.step('kthimi nga borxhi, dhe me para pa internet');

    /* ── Skadencat sipas distributorit ── */
    await d.go('stock');
    await d.tab('Skadencat');
    await d.choose('Afati', 'Brenda 90 ditësh');
    await d.see(panel('Distributori Qendror'));
    await d.shot('p4-skadencat');
    await d.tap(find.widgetWithText(Btn, 'Shkruaji').first);
    await d.wait(find.byKey(const ValueKey('f:Mesazhi')));
    expect(t.widget<TextField>(find.byKey(const ValueKey('f:Mesazhi'))).controller!.text, contains('A mund ta merrni mbrapsht?'));
    await d.press('WhatsApp');
    expect(opened.single.toString(), startsWith('https://wa.me/38344000333?text='));
    final exp = await rows('/stock/expiring?storeId=${session.store.s('id')}&days=90');
    await d.tap(find.widgetWithText(Btn, 'Kthe mallin').first);
    await d.wait(find.text('Kthe mall te distributori'));
    for (final e in exp.map((e) => e.s('product')).toSet()) {
      await d.see(find.byWidgetPredicate((w) => w is Cell && w.label == 'Sasia: $e'));
    }
    await d.press(find.byWidgetPredicate((w) => w is Btn && w.label.startsWith('Kthe, ')).evaluate().map((e) => (e.widget as Btn).label).last);
    await d.wait(find.byType(Dialog), gone: true);
    await d.wait(find.text('Asnjë produkt nuk skadon në këtë afat.'));
    d.step('skadencat: mesazhi te distributori dhe kthimi me një klikim');

    /* ── 5 produktet e ditës ── */
    await d.go('home');
    await d.see(find.text('Numëro 5 produkte sot'));
    await d.press('Numëro');
    await d.see(panel('Numëro 5 produkte sot'));
    final list = await rows('/stock/today?storeId=${session.store.s('id')}'), stock = {for (final p in await rows('/products?storeId=${session.store.s('id')}')) p.s('id'): p};
    await d.press('Ruaj numërimin');
    await d.said('Shkruani sasinë');
    double have(int i) => stock[list[i].s('id')]!.n('qty');
    await d.type('Sot: ${list[0].s('name')}', '${have(0)}'.replaceAll('.', ','));
    await d.type('Sot: ${list[1].s('name')}', '${have(1) - 1}'.replaceAll('.', ','));
    await d.shot('p5-numerimi');
    await d.press('Ruaj numërimin');
    await d.said('1 me diferencë');
    await d.see(panel('Numëro 3 produkte sot'));
    await d.see(find.textContaining('-1 '));
    await wire.cut();
    await d.type('Sot: ${list[2].s('name')}', '${have(2)}'.replaceAll('.', ','));
    await d.press('Ruaj numërimin');
    await d.said('Dërgohet kur të kthehet interneti');
    await d.see(panel('Numëro 2 produkte sot'));
    await wire.plug();
    await online('Numërimi nuk u dërgua');
    await d.see(panel('Numëro 2 produkte sot'));
    d.step('5 produktet e ditës, edhe pa internet');

    /* ── Raportet ── */
    await d.go('reports');
    await d.tab('Punëtorët');
    await d.see(find.text('Pronari Demo'));
    await d.shot('p6-kujdesi');
    await d.tap(find.text('Pronari Demo').last);
    await d.wait(find.byType(Dialog));
    await d.shut();
    await d.tab('Kursimet');
    await d.see(find.text('Mungesa të gjetura'));
    await d.see(find.text('1 nga 3 produkte të numëruara'));
    await d.shot('p7-kursimet');
    d.step('raporti për secilin punëtor dhe kursimet');

    await d.tab('Shitjet');
    await d.press('Librat për EDI');
    await d.wait(find.text('Libri i Blerjes'));
    await d.choose('Muaji', _month(DateTime.now()));
    await d.see(find.textContaining('mungon numri fiskal'));
    await d.shot('p8-edi');
    await d.press('Libri i Shitjes');
    await d.press('Libri i Blerjes');
    await d.until(() => saved.length == 2, 'Librat nuk u ruajtën');
    final month = today().substring(0, 7), sales = readTables(saved['Libri-i-Shitjes-$month.xlsx']!).first, buys = readTables(saved['Libri-i-Blerjes-$month.xlsx']!).first;
    expect(cellText(sales.rows[2][12]), '[12]');
    expect(cellText(sales.rows[3][4]), '1');
    expect(cellText(buys.rows[2][12]), '[43]');
    await d.press('Hape');
    await d.wait(find.text('Ndrysho të dhënat'));
    await d.press('Ndrysho të dhënat');
    await d.type('Nr. fiskal (NUI)', '810000001');
    await d.type('Nr. i TVSH-së', '330000001');
    await d.press('Ruaj');
    await d.said('U ruajt.');
    expect(J.of(await api.call('/reports/edi/check?month=${today()}')).l('problems').where((p) => p.b('bad')), isEmpty);
    d.step('librat për EDI në mostrën e ATK-së');

    /* ── Kutia ── */
    await d.go('home');
    await d.tap(find.byTooltip('Kërko ose pyet').or(find.text('Kërko ose pyet')));
    await t.enterText(find.byKey(const ValueKey('f:Kërko ose pyet')), 'sa duhet të paguaj këtë javë');
    await d.wait(find.textContaining('brenda 7 ditësh'));
    await d.shut();
    await d.go('finance');
    await d.tap(within(panel('Shpenzimet që përsëriten'), find.textContaining('Qiraja')));
    await d.press('Ndale');
    await d.tap(find.widgetWithText(Btn, 'Ndale').last);
    await d.wait(find.textContaining('Shtoni qiranë'));
    d.step('pyetja për javën, dhe ndalja e shpenzimit');
  }, timeout: const Timeout(Duration(minutes: 9)));
}

String _month(DateTime d) => '${const ['Janar', 'Shkurt', 'Mars', 'Prill', 'Maj', 'Qershor', 'Korrik', 'Gusht', 'Shtator', 'Tetor', 'Nëntor', 'Dhjetor'][d.month - 1]} ${d.year}';

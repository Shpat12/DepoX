// Dita e punës së çdo roli, me internetin që shkëputet në mes: arkëtarja, depoisti, pronari.
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/dates.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/money.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/lock.dart';
import 'package:marketetos/shell.dart' as shell;
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';

import 'drive.dart';

/// Kodi 6-shifror, si ta llogariste telefoni.
String phoneCode(String secret) {
  const abc = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  final bits = secret.replaceAll('=', '').split('').map((c) => abc.indexOf(c).toRadixString(2).padLeft(5, '0')).join();
  final key = [for (var i = 0; i + 8 <= bits.length; i += 8) int.parse(bits.substring(i, i + 8), radix: 2)];
  final h = Hmac(sha1, key).convert((ByteData(8)..setUint64(0, DateTime.now().millisecondsSinceEpoch ~/ 30000)).buffer.asUint8List()).bytes, o = h.last & 15;
  return '${(((h[o] & 127) << 24) | (h[o + 1] << 16) | (h[o + 2] << 8) | h[o + 3]) % 1000000}'.padLeft(6, '0');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('rolet dhe puna pa internet', (t) async {
    final d = Drive(t), wire = Wire();
    Finder text(String s) => find.text(s);
    Future<void> cut() async {
      await wire.cut();
      await api.call('/info').then((_) {}, onError: (_) {});
      await d.wait(text('Pa internet'));
    }

    Future<void> plug() async {
      await wire.plug();
      await session.tick();
      await d.wait(find.textContaining('pa dërguar'), gone: true, s: 25);
      expect(offline.of(session.businessId), isEmpty);
    }

    bool phone() => find.textContaining('Shporta (').evaluate().isNotEmpty;
    Future<void> basket() async {
      if (phone()) await d.tap(find.textContaining('Shporta ('));
    }

    Future<void> unbasket() async {
      if (find.byTooltip('Mbyll shportën').evaluate().isNotEmpty) await d.tap(find.byTooltip('Mbyll shportën'));
    }

    Future<List<J>> rows(String path) async => J.list(await api.call(path));
    Future<double> stock(String n) async => (await rows('/products?storeId=${session.store.s('id')}')).firstWhere((p) => p.s('name') == n).n('qty');

    /* ── Përgatitja: pronari mbyll arkën që demo e la hapur ── */
    await wire.plug();
    await d.start('127.0.0.1:${wire.port}', 'rolet');
    await d.login('pronari', 'demo1234');
    await d.said('Mirë se erdhe');
    final till = (await rows('/shifts')).firstWhere((s) => !s.has('closedAt'));
    await api.call('/shifts/${till.s('id')}/close', body: {'countedCash': 100});
    await d.tap(find.byTooltip('Dil'));

    /* ── Arkëtarja: arka hapet pa internet edhe pse në këtë pajisje nuk është hapur kurrë ── */
    await d.login('arketari', 'demo1234');
    await d.said('Mirë se erdhe');
    await d.ready();
    await cut();
    await d.go('pos');
    await d.type('Paratë në sirtar në fillim', '30');
    await d.shot('30-arka-pa-internet');
    await d.press('Hap arkën');
    await d.wait(text('Skanoni produktin e parë.').or(find.textContaining('Shporta (')));
    d.step('arkëtarja: arka hapet herën e parë pa internet');

    await d.scan('5449000000439'); // 1,70
    await basket();
    await d.press('Cash');
    await d.type('Klienti dha', '5');
    await d.press('Përfundo (Enter)');
    await d.said('Kusuri 3,30');
    await d.scan('3830001000097'); // 1,85
    await basket();
    await d.press('Me borxh ose pagesë e ndarë');
    await d.type('Kërko klientin', 'hoxha');
    await d.tap(find.descendant(of: find.byType(ListTile), matching: text('Familja Hoxha')));
    await d.press('Përfundo shitjen');
    await basket();
    await d.wait(text('Hyrje / dalje parash'));
    await d.press('Hyrje / dalje parash');
    await d.type('Shuma', '10');
    await d.type('Arsyeja', 'Iu dorëzuan pronarit');
    await d.press('Ruaj');
    await d.said('Dërgohet kur të kthehet interneti');
    await d.press('Mbyll arkën');
    await d.type('Sa para ka realisht në sirtar?', '21');
    await d.press('Mbyll arkën');
    await d.said('Nuk ka internet');
    await d.shot('31-mbyllja-pa-internet');
    await d.press('Mbaro');
    await d.wait(text('Paratë në sirtar në fillim'));
    d.step('arkëtarja: shitja, borxhi, dalja e parave dhe mbyllja pa internet');

    for (final e in const {'home': 'Shitjet e mia sot', 'sales': 'Historia e shitjeve', 'shifts': 'Asnjë turn në këtë periudhë.', 'settings': 'Kjo pajisje'}.entries) {
      await d.go(e.key);
      await d.wait(text(e.value).or(find.textContaining('Hapur')));
      d.step('arkëtarja pa internet: ${e.key}');
    }
    expect(find.textContaining('Mbyllje arke'), findsOneWidget);
    await plug();
    final shift = (await rows('/shifts')).first, detail = J.of(await api.call('/shifts/${shift.s('id')}'));
    expect(detail.n('expectedCash'), 21.7); // 30 + 1,70 − 10
    expect(detail.n('difference'), -.7);
    expect(detail.j('totals').i('sales'), 2);
    expect((await rows('/shifts')).length, greaterThan(0));
    d.step('arkëtarja: gjithçka u dërgua me renditje, diferenca -0,70 €');

    /* ── PIN-i dhe ndërrimi i punëtorëve ── */
    await d.go('settings');
    await d.type('PIN-i i ri', '2580');
    await d.press('Ndiz kyçjen');
    await d.said('Kyçja e ekranit u ndez.');
    await d.tap(find.byTooltip('Kyç ekranin'));
    await d.tap(text('Përdorues tjetër, me fjalëkalim'));
    await d.login('depoisti', 'demo1234');
    await d.said('Mirë se erdhe');
    await d.ready();
    await d.go('settings');
    await d.type('PIN-i i ri', '1470');
    await d.press('Ndiz kyçjen');
    await d.wait(text('Fike'));
    await cut();
    await d.tap(find.byTooltip('Kyç ekranin'));
    await d.tap(find.byKey(const ValueKey('kush:Arta Krasniqi')));
    await d.shot('32-nderrimi');
    await d.pin('1470');
    await d.wait(text('PIN-i është i gabuar.'));
    await d.pin('2580');
    await d.wait(text('Paratë në sirtar në fillim'));
    expect(session.me.s('username'), 'arketari');
    expect(shell.page.value, 'pos');
    await d.tap(find.byTooltip('Kyç ekranin'));
    await d.tap(find.byKey(const ValueKey('kush:Blerim Gashi')));
    await d.pin('1470');
    await d.said('Mirë se erdhe, Blerim');
    d.step('PIN: ndërrimi i punëtorëve pa internet');

    /* ── Depoisti pa internet ── */
    for (final e in const {'home': 'Afër përfundimit', 'products': 'Oriz 1kg', 'stock': 'Minimumi', 'supply': 'Distributori'}.entries) {
      await d.go(e.key);
      await d.see(text(e.value));
      d.step('depoisti pa internet: ${e.key}');
    }
    for (final hidden in ['Arka', 'Financat', 'Raportet', 'Punëtorët']) {
      expect(text(hidden), findsNothing, reason: hidden);
    }
    await d.go('supply');
    await d.press('Prano mall');
    await d.choose('Distributori', 'Distributori Qendror');
    await d.search('oriz');
    await d.type('Sasia: Oriz 1kg', '12');
    // Kostoja është e fshehur për depoistin: çmimi bosh nuk pranohet, që të mos hyjë malli me 0 €.
    await d.tap(find.textContaining('Prano, '));
    await d.said('Shkruani çmimin e blerjes');
    await d.type('Çmimi i blerjes: Oriz 1kg', '1,40');
    await d.shot('33-pranimi-pa-internet');
    await d.tap(find.textContaining('Prano, '));
    await d.said('Malli u fut në stok. Dërgohet');
    await d.go('stock');
    await d.type('Emri ose barkodi', 'oriz');
    await d.wait(text('48 copë')); // 37 − 1 e shitur + 12
    await d.tap(text('Oriz 1kg'));
    await d.choose('Veprimi', 'Dëmtuar ose skaduar');
    await d.type('Sasia (copë)', '2');
    await d.type('Arsyeja', 'U gris thesi');
    await d.press('Ruaj');
    await d.said('Stoku u korrigjua. Dërgohet');
    await d.wait(text('46 copë'));
    await d.tab('Inventarizimi');
    await d.search('makarona');
    await d.type('Numëruar: Makarona 500g', '55');
    await d.press('Përfundo inventarin');
    await d.said('Inventari u ruajt. Dërgohet');
    await plug();
    expect(await stock('Oriz 1kg'), 46);
    expect(await stock('Makarona 500g'), 55);
    expect((await rows('/supply/purchases')).first.n('total'), 16.8);
    d.step('depoisti: pranimi, dëmtimi dhe inventari pa internet u dërguan');

    // PIN i harruar kur serveri nuk përgjigjet: dalja punon.
    await cut();
    await d.tap(find.byTooltip('Kyç ekranin'));
    await d.tap(find.textContaining('Kam harruar PIN-in'));
    await d.wait(text('Kyçuni'), s: 20);
    await d.wait(find.textContaining('Hyr me PIN (Arta'));
    expect(lock.people.map((x) => x.$2), ['Arta Krasniqi']);
    await d.shot('34-kycja-me-pin');
    d.step('PIN i harruar pa internet: dalja nuk bllokohet');

    /* ── Pronari ── */
    await wire.plug();
    await d.login('pronari', 'demo1234');
    await d.said('Mirë se erdhe');
    await d.ready();
    final sale = J.of(await api.call('/sales?from=${today(-2)}&to=${today()}')).l('rows').firstWhere((s) => s.s('methods') == 'cash' && s.n('returned') == 0 && s.i('items') > 0);
    final sold = J.of(await api.call('/sales/${sale.s('id')}'));
    // Arka duhet të jetë e hapur që paratë e kthimit të dalin prej saj.
    await d.go('pos');
    await d.type('Paratë në sirtar në fillim', '80');
    await d.press('Hap arkën');
    await d.wait(text('Skanoni produktin e parë.').or(find.textContaining('Shporta (')));
    await session.warm();
    await d.go('sales');
    await d.tap(text('7 ditë'));
    await d.wait(text('#${sale.i('number')}'));
    final debt = (await rows('/customers')).firstWhere((c) => c.s('name') == 'Familja Hoxha').n('balance');
    expect(debt, 1.85);
    final owed = (await rows('/supply/suppliers')).first.n('debt');
    await cut();
    await d.go('home');
    await d.go('sales');
    await d.tap(text('7 ditë'));
    await d.tap(text('#${sale.i('number')}'));
    await d.press('Kthim malli');
    final part = sold.l('items').first;
    await d.type('Sasia: ${part.s('name')}', numText(part.n('qty')));
    await d.type('Arsyeja', 'I prishur');
    await d.press('Kthe ${money(part.n('total'))}');
    await d.said('Kthimi u regjistrua');
    await d.shot('35-kthimi-pa-internet');
    await d.shut();
    await d.go('finance');
    await d.press('Shpenzim i ri');
    await d.choose('Lloji', 'Uji');
    await d.type('Shuma', '12,30');
    await d.press('Ruaj');
    await d.said('Shpenzimi u regjistrua. Dërgohet');
    await d.see(text('Pret internetin'));
    await d.go('customers');
    await d.tap(text('Familja Hoxha'));
    await d.wait(find.text('Prano pagesë').or(find.textContaining('nuk është ruajtur')));
    d.step('pronari pa internet: kthimi, shpenzimi; klienti hapet ose e thotë qartë pse jo');
    await d.shut();
    for (final e in const {'home': 'Shitjet sot', 'products': 'Oriz 1kg', 'stock': 'Minimumi', 'finance': 'Fitimi neto', 'reports': 'Orët më të ngarkuara', 'shifts': 'Turnet e arkës', 'settings': 'Kjo pajisje'}.entries) {
      await d.go(e.key);
      await d.see(text(e.value));
      d.step('pronari pa internet: ${e.key}');
    }
    await plug();
    expect(J.of(await api.call('/sales/${sale.s('id')}')).l('returns').single.n('total'), part.n('total'));
    expect((await rows('/expenses')).any((e) => e.s('category') == 'Uji' && e.n('amount') == 12.3), isTrue);
    await d.go('customers');
    await d.tap(text('Familja Hoxha'));
    await d.press('Prano pagesë');
    await d.type('Shuma', '0,85');
    await cut();
    await d.press('Regjistro pagesën');
    await d.said('Pagesa u regjistrua. Dërgohet');
    await d.shut();
    await d.go('supply');
    await d.tab('Distributorët dhe borxhet');
    await d.wait(text(money(owed)));
    await plug();
    expect((await rows('/customers')).firstWhere((c) => c.s('name') == 'Familja Hoxha').n('balance'), 1);
    d.step('pronari: të gjitha u dërguan, borxhi i klientit del saktë');

    /* ── Raporti i vitit dhe skedari ── */
    await d.go('reports');
    await d.tab('Viti');
    await d.see(find.textContaining('Pasqyra e vitit'));
    await d.shot('36-viti');
    final y = J.of(await api.call('/reports/year?year=${DateTime.now().year}')).j('total'), f = J.of(await api.call('/reports/finance?from=${DateTime.now().year}-01-01&to=${today()}'));
    expect([y.n('revenue'), y.n('vat'), y.n('netProfit')], [f.n('revenue'), f.n('vat'), f.n('netProfit')]);
    await d.go('home');
    await d.go('reports');
    await d.choose('Grupimi', 'Sipas viteve');
    await d.wait(text('Orët më të ngarkuara'));
    final x = await api.download('/reports/accountant?from=${today(-30)}&to=${today()}');
    expect(String.fromCharCodes(x.take(2)), 'PK');
    d.step('viti: njësoj me Financat deri në cent; skedari i kontabilistit');

    /* ── Kuponi fiskal, në provë ── */
    await d.go('settings');
    await d.type('Nr. fiskal (NUI)', '601138177');
    Finder panel(String title, String button) => find.descendant(of: find.byWidgetPredicate((w) => w is Panel && w.title == title), matching: find.widgetWithText(Btn, button));
    await d.tap(panel('Biznesi', 'Ruaj'));
    await d.said('Cilësimet u ruajtën.');
    await d.choose('Gjendja', 'Provë (nuk vlen si kupon fiskal)');
    await d.type('Numri i fiskalizimit', 'F-1');
    await d.type('Application ID', '1234');
    await d.type('Nr. i degës: ${session.store.s('name')}', '1');
    await d.type('Qyteti: ${session.store.s('name')}', 'Prishtinë');
    await d.tap(panel('Kuponi fiskal (Kosovë)', 'Ruaj'));
    await d.press('Regjistro këtë pajisje');
    await d.type('Numri i arkës (Pos ID)', '3');
    await d.press('Regjistro');
    await d.see(find.textContaining('Nr. 3, regjistruar'));
    await d.shot('37-fiskal');
    Future<J> coupons() async => J.of(await api.call('/fiscal/coupons?from=${today()}&to=${today()}'));
    await d.go('pos');
    await d.scan('5449000000439');
    await d.scan('3830001000011');
    await basket();
    await d.press('Cash');
    await d.press('Përfundo (Enter)');
    await d.said('u regjistrua');
    await cut();
    await d.scan('5449000000439');
    await basket();
    await d.press('Cash');
    await d.press('Përfundo (Enter)');
    await d.said('U ruajt në pajisje');
    await unbasket();
    await plug();
    final list = (await coupons()).l('rows');
    // Nënshkrimin e kontrollon serveri; kuponi i gabuar do të ishte «failed» me këtë shënim.
    expect(list.map((c) => '${c.i('couponNo')} ${c.s('error').contains('ënshkrim')}'), ['20103 false', '10103 false']);
    await d.go('sales');
    final last = J.of(await api.call('/sales')).l('rows').first;
    await d.tap(text('#${last.i('number')}'));
    await d.press('Kthim malli');
    await d.press('Krejt');
    await d.type('Arsyeja', 'Prova');
    await d.press('Kthe 1,70 €');
    await d.said('Kthimi u regjistrua');
    await d.shut();
    final back = (await coupons()).l('rows').first;
    expect([back.i('type'), back.i('couponNo'), back.n('total')], [3, 30103, 1.7]);
    d.step('kuponi fiskal: shitja me dhe pa internet, kthimi; serveri e pranon nënshkrimin');

    /* ── Kyçja me dy hapa ── */
    Finder two(Finder f) => find.descendant(of: find.byWidgetPredicate((w) => w is Panel && w.title == 'Kyçja me dy hapa'), matching: f);
    await d.go('settings');
    await d.see(text('Kyçja me dy hapa'));
    Future<void> fill(String key, String v) async {
      await d.tap(two(find.byKey(ValueKey('f:$key'))));
      await t.enterText(two(find.byKey(ValueKey('f:$key'))), v);
      await d.tick();
    }

    await fill('Fjalëkalimi im', 'demo1234');
    await d.tap(two(find.widgetWithText(Btn, 'Vazhdo')));
    await d.see(find.textContaining('Ose shkruajeni me dorë'));
    await d.shot('38-dy-hapa');
    final secret = t.widget<SelectableText>(find.byWidgetPredicate((w) => w is SelectableText && (w.data ?? '').startsWith('Ose'))).data!.split(': ').last;
    await fill('2. Kodi 6-shifror që shfaqet', phoneCode(secret));
    await d.tap(two(find.widgetWithText(Btn, 'Ndize')));
    await d.see(text('I ruajta kodet'));
    final spare = t.widget<SelectableText>(find.byWidgetPredicate((w) => w is SelectableText && (w.data ?? '').contains('\n'))).data!.split('\n');
    expect(spare.length, 8);
    await d.press('I ruajta kodet');
    await d.tap(find.byTooltip('Dil'));
    await d.login('pronari', 'demo1234');
    await d.type('Kodi nga telefoni', '000000');
    await d.press('Kyçu');
    await d.tick(600);
    expect(text('Kodi nga telefoni'), findsOneWidget);
    await d.type('Kodi nga telefoni', spare.first);
    await d.press('Kyçu');
    await d.said('Mirë se erdhe');
    await d.go('settings');
    await d.see(text('Kyçja me dy hapa'));
    await fill('Fjalëkalimi im', 'demo1234');
    await fill('Kodi', spare[1]);
    await d.tap(two(find.widgetWithText(Btn, 'Fike')));
    await d.said('Kyçja me dy hapa u fik.');
    d.step('dy hapat: ndezja, kodi i gabuar, kodi rezervë, fikja');
    expect(jsonEncode(local.json('users')), isNot(contains('demo1234')));
    await wire.cut();
  }, timeout: const Timeout(Duration(minutes: 12)));
}

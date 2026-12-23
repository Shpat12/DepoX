// Gabimet njerëzore në çdo faqe, siguria e të dhënave, Menaxheri dhe Financieri.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/dates.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/files.dart';
import 'package:marketetos/main.dart' show Logo;
import 'package:marketetos/pages/safety.dart';
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'drive.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('gabimet njerëzore, siguria, menaxheri dhe financieri', (t) async {
    final d = Drive(t), wire = Wire();
    Finder text(String s) => find.text(s);
    Future<List<J>> rows(String path) async => J.list(await api.call(path));
    Future<J> product(String n) async => (await rows('/products?storeId=${session.store.s('id')}')).firstWhere((p) => p.s('name') == n);
    Future<int> count(String path) async => (await rows(path)).length;
    Future<int> sales() async => J.of(await api.call('/sales')).j('totals').i('count');

    /// Dialogu i sipërm mbyllet pa kryer asgjë.
    Future<void> cancel() => d.tap(find.descendant(of: find.byType(Dialog).last, matching: find.widgetWithText(Btn, 'Anulo')));
    Future<void> warned(String part, {bool go = true}) async {
      await d.wait(text('Kontrolloni edhe një herë').or(find.textContaining(part)));
      expect(find.textContaining(part), findsWidgets, reason: part);
      go ? await d.press('Po, vazhdo') : await cancel();
    }

    await wire.plug();
    await d.start('127.0.0.1:${wire.port}', 'gabimet');
    await d.login('pronari', 'demo1234');
    await d.said('Mirë se erdhe');
    await d.ready();

    /* ── Arka ── */
    await d.go('pos');
    await d.wait(text('Skanoni produktin e parë.').or(find.textContaining('Shporta (')));
    bool phone() => find.textContaining('Shporta (').evaluate().isNotEmpty;
    Future<void> basket() async {
      if (phone()) await d.tap(find.textContaining('Shporta ('));
    }

    Future<void> empty() async {
      await d.tap(find.byTooltip('Zbraz shportën'));
      if (find.byTooltip('Mbyll shportën').evaluate().isNotEmpty) await d.tap(find.byTooltip('Mbyll shportën'));
    }

    Future<void> enter(String v) async {
      await d.type('Skano ose kërko produkt', v);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await d.tick(400);
    }

    final before = await sales(), flour = (await product('Miell 5kg')).n('qty');
    await enter('8*3830001000110'); // në stok 6
    await basket();
    await d.wait(find.textContaining('në stok 6'));
    await d.shot('40-pa-stok');
    await d.press('Cash');
    await warned('në stok ka vetëm 6 copë, po shisni 8', go: false);
    expect(await sales(), before);
    await d.press('Cash');
    await warned('në stok ka vetëm 6');
    await d.type('Klienti dha', '3830001000110');
    await d.press('Përfundo (Enter)');
    await d.said('Mos skanuat një barkod');
    await d.type('Klienti dha', '900');
    await d.press('Përfundo (Enter)');
    await d.said('Mos skanuat një produkt');
    await d.type('Klienti dha', '-5');
    await d.press('Përfundo (Enter)');
    await d.said('nën zero');
    await d.type('Klienti dha', '30');
    await d.press('Përfundo (Enter)');
    await d.said('Kusuri 2,80');
    expect((await product('Miell 5kg')).n('qty'), flour - 8);
    d.step('arka: stoku i pamjaftueshëm paralajmërohet, barkodi si para nuk pranohet');

    await enter('100*3830001000042'); // Ujë, 18 në stok
    await enter('1,5*3830001000059');
    await d.said('shitet me copë të plota');
    await enter('99999*3830001000059');
    await d.said('shumë e madhe');
    await enter('0*3830001000059');
    await basket();
    await d.press('Kartelë');
    await warned('a janë vërtet 100 copë', go: false);
    await empty();
    d.step('arka: 100 copë pyetet, gjysma e copës dhe sasia zero nuk hyjnë');

    await d.go('settings');
    await d.choose('Kur stoku nuk mjafton në arkë', 'Ndalo shitjen');
    await d.tap(find.descendant(of: find.byWidgetPredicate((w) => w is Panel && w.title == 'Biznesi'), matching: find.widgetWithText(Btn, 'Ruaj')));
    await d.said('Cilësimet u ruajtën.');
    await d.go('pos');
    await enter('3830001000110');
    await basket();
    await d.press('Cash');
    await d.wait(text('Nuk ka mjaft stok'));
    await d.shot('41-ndalim');
    await d.press('Kthehu te shporta');
    expect(find.byKey(const ValueKey('f:Klienti dha')), findsNothing);
    await empty();
    await d.go('settings');
    await d.choose('Kur stoku nuk mjafton në arkë', 'Lejo pa pyetur');
    await d.tap(find.descendant(of: find.byWidgetPredicate((w) => w is Panel && w.title == 'Biznesi'), matching: find.widgetWithText(Btn, 'Ruaj')));
    await d.said('Cilësimet u ruajtën.');
    await d.go('pos');
    await enter('3830001000110');
    await basket();
    await d.press('Cash');
    await d.wait(find.byKey(const ValueKey('f:Klienti dha')));
    await cancel();
    await empty();
    d.step('cilësimi i stokut: ndalo dhe lejo');

    /* ── Produktet ── */
    await d.go('products');
    final n = await count('/products');
    await d.press('Produkt i ri');
    await d.press('Ruaj');
    await d.wait(text('Plotësojeni këtë fushë'));
    await d.type('Emri', 'Oriz 1kg');
    await d.type('Barkodi', '3830001000098');
    await d.type('Çmimi i blerjes', '2');
    await d.type('Çmimi i shitjes', '1.500');
    await d.press('Ruaj');
    await d.said('Shkruani 1500 ose 1,500');
    await d.type('Çmimi i shitjes', '1,555');
    await d.press('Ruaj');
    await d.said('Më së shumti 2 shifra');
    await d.type('Çmimi i shitjes', '1,5');
    await d.type('TVSH %', '17');
    await d.press('Ruaj');
    await d.wait(find.textContaining('Ekziston tashmë një produkt me emrin'));
    for (final part in ['shitet me humbje', 'nuk është normë e Kosovës', 'duket i shkruar gabim']) {
      expect(find.textContaining(part), findsWidgets, reason: part);
    }
    await d.shot('42-produkti');
    await cancel();
    await d.type('Emri', 'Prova gabimesh');
    await d.type('Barkodi', '3830001000097'); // i orizit
    await d.type('TVSH %', '18');
    await d.type('Çmimi i shitjes', '3');
    await d.press('Ruaj');
    await warned('Barkodi 3830001000097 duket');
    await d.said('i takon produktit «Oriz 1kg»');
    expect(await count('/products'), n);
    await d.type('Barkodi', '');
    await d.press('Ruaj');
    await d.said('Produkti u shtua.');
    expect(await count('/products'), n + 1);
    d.step('produkti: pa emër, çmim i dyshimtë, emër dhe barkod i përsëritur');

    pickDoc = (_) async => (name: 'x.csv', bytes: utf8.encode('emri;barkodi;kategoria;cmimi shitjes;cmimi blerjes;stoku\nImport Një;;Pije;1,20;0,80;5\nImport Dy;3830001000097;Pije;1,95;1,40;40\n'));
    await d.press('Importo CSV');
    await d.press('Zgjidh skedarin');
    await d.press('Importo 2 produkte');
    await d.said('1 të reja, 1 të përditësuara');
    pickDoc = (_) async => (name: 'x.csv', bytes: utf8.encode('emri;cmimi shitjes\nKeq;abc\n'));
    await d.press('Importo CSV');
    await d.press('Zgjidh skedarin');
    await d.tick(500);
    expect(find.textContaining('Importo 1'), findsNothing);
    await d.shut();
    d.step('importi: i mirë hyn, i prishur jo');

    /* ── Pranimi ── */
    await d.go('supply');
    Future<void> receive(String invoice, String price) async {
      await d.press('Prano mall');
      await d.choose('Distributori', 'Distributori Qendror');
      await d.type('Nr. i faturës', invoice);
      await d.search('makarona');
      await d.type('Sasia: Makarona 500g', '10');
      await d.type('Çmimi i blerjes: Makarona 500g', price);
      await d.tap(find.textContaining('Prano, '));
    }

    final pasta = (await product('Makarona 500g')).n('qty');
    await receive('PG-1', '5,80');
    await warned('është larg çmimit të zakonshëm', go: false);
    await d.type('Çmimi i blerjes: Makarona 500g', '0,58');
    await d.tap(find.textContaining('Prano, '));
    await d.said('Malli u fut në stok.');
    await receive('pg-1', '0,58');
    await d.wait(text('Fatura duket e përsëritur'));
    await d.shot('43-fatura-dy-here');
    await cancel();
    await cancel();
    expect((await product('Makarona 500g')).n('qty'), pasta + 10);
    d.step('pranimi: çmimi dhjetë herë më i lartë dhe fatura e përsëritur');

    /* ── Stoku ── */
    await d.go('stock');
    await d.type('Emri ose barkodi', 'makarona');
    await d.tap(text('Makarona 500g'));
    await d.choose('Veprimi', 'Hiq nga stoku');
    await d.type('Sasia (copë)', '5000');
    await d.type('Arsyeja', 'x');
    await d.press('Ruaj');
    await warned('Stoku do të dalë nën zero', go: false);
    await d.shut();
    await d.tab('Inventarizimi');
    await d.search('makarona');
    await d.type('Numëruar: Makarona 500g', 'abc');
    await d.press('Përfundo inventarin');
    await d.said('Nuk është numër');
    await d.type('Numëruar: Makarona 500g', '700');
    await d.press('Përfundo inventarin');
    await d.wait(text('Diferenca të mëdha'));
    await cancel();
    expect((await product('Makarona 500g')).n('qty'), pasta + 10);
    await d.type('Numëruar: Makarona 500g', '${(pasta + 9).round()}');
    await d.press('Përfundo inventarin');
    await d.said('Inventari u ruajt');
    d.step('stoku: nën zero dhe diferenca e madhe pyeten, shkronjat nuk pranohen');

    /* ── Shpenzimet: zero, i madh, i përsëritur, klikim i dyfishtë ── */
    await d.go('finance');
    Future<void> spend(String v) async {
      await d.press('Shpenzim i ri');
      await d.choose('Lloji', 'Uji');
      await d.type('Shuma', v);
      await d.press('Ruaj');
    }

    await spend('0');
    await d.said('Shkruani shumën.');
    await d.type('Shuma', '7000');
    await d.press('Ruaj');
    await warned('A është shuma e saktë', go: false);
    await d.type('Shuma', '11,11');
    // Dy klikime të shpejta: shpenzimi hyn një herë.
    final save = d.button('Ruaj').hitTestable();
    await t.tap(save);
    await t.tap(save, warnIfMissed: false);
    await d.said('Shpenzimi u regjistrua.');
    await d.tick(800);
    expect((await rows('/expenses')).where((e) => e.n('amount') == 11.11).length, 1);
    await spend('11,11');
    await warned('Një shpenzim i njëjtë', go: false);
    await d.shut();
    d.step('shpenzimet: zero, i madh, i përsëritur dhe klikimi i dyfishtë');

    /* ── Klientët ── */
    await d.go('customers');
    await d.press('Klient i ri');
    await d.type('Emri', 'Agim Berisha');
    await d.press('Ruaj');
    await warned('Ekziston tashmë një klient', go: false);
    await d.type('Emri', 'Klient Prove');
    await d.type('Borxhi nga fletorja e vjetër', '20');
    await d.press('Ruaj');
    await d.said('U ruajt.');
    await d.tap(text('Klient Prove'));
    await d.press('Prano pagesë');
    await d.type('Shuma', '25');
    await d.press('Regjistro pagesën');
    await d.said('Shuma duhet të jetë deri në 20,00');
    await cancel();
    await d.shut();
    d.step('klientët: emri i përsëritur dhe pagesa më e madhe se borxhi');

    /* ── Siguria e të dhënave ── */
    final usb = Directory('${(await getTemporaryDirectory()).path}/usb-${DateTime.now().millisecondsSinceEpoch}')..createSync();
    File copy(String part) => usb.listSync().whereType<File>().firstWhere((f) => f.path.contains(part));
    pickFolder = () async => usb.path;
    await d.go('settings');
    await d.see(text('Të enkriptuara'));
    expect((await rows('/devices')).single.b('encrypted'), isTrue);
    await d.press('Fik enkriptimin');
    await d.type('Fjalëkalimi im', 'gabim-gabim');
    await d.press('Fike');
    await d.said('gabuar');
    expect(local.vault.encrypted, isTrue);
    await d.type('Fjalëkalimi im', 'demo1234');
    await d.press('Fike');
    await d.said('Enkriptimi u fik.');
    await d.see(text('Të hapura'));
    await d.shot('44-siguria');
    await d.press('Ndiz enkriptimin');
    await d.type('Fjalëkalimi im', 'demo1234');
    await d.press('Ndize');
    await d.said('Enkriptimi u ndez.');
    expect((await rows('/audit')).any((a) => a.s('summary').contains('Fiku enkriptimin')), isTrue);

    await d.choose('Kur ruhet', 'Vetëm kur nuk ka internet');
    await d.press('Zgjidh');
    await d.press('Ruaj zgjedhjen');
    await d.said('Kopja u ndez.');
    await wire.cut();
    await api.call('/info').then((_) {}, onError: (_) {});
    await d.go('finance');
    await spend('3,33');
    await d.said('Dërgohet kur të kthehet');
    await d.until(() => usb.listSync().isNotEmpty, 'Kopja nuk u shkrua në USB');
    final kept = copy('pajisja').readAsBytesSync();
    expect(latin1.decode(kept).contains('3.33'), isFalse);
    // «Prishet kompjuteri»: radha humbet, por kopja në USB e kthen.
    local.db.execute('delete from queue');
    offline.reload();
    await wire.plug();
    await session.tick();
    expect((await rows('/expenses')).any((e) => e.n('amount') == 3.33), isFalse);
    pickDoc = (_) async => (name: 'k.kopje', bytes: kept);
    await d.go('settings');
    await d.press('Rikthe veprimet nga USB');
    await d.type('Fjalëkalimi im', 'demo1234');
    await d.press('Riktheji');
    await d.said('1 veprime u kthyen');
    await d.tick(1500);
    expect((await rows('/expenses')).where((e) => e.n('amount') == 3.33).length, 1);
    d.step('siguria: enkriptimi fiket vetëm me fjalëkalim, shitjet kthehen nga USB-ja');

    await d.press('Krijo kodin e kopjes');
    await d.type('Fjalëkalimi im', 'demo1234');
    await d.press('Vazhdo');
    await d.wait(text('Shkruajeni këtë kod në letër'));
    final code = RegExp(r'[A-Z2-9]{5}(-[A-Z2-9]{5}){4}').firstMatch(t.widgetList<Text>(find.byType(Text)).map((w) => w.data ?? '').join(' '))![0]!;
    await d.type('Shkruani 5 shenjat e fundit të kodit', 'XXXXX');
    await d.press('E shkrova');
    await d.said('Nuk përputhet');
    await d.type('Shkruani 5 shenjat e fundit të kodit', code.split('-').last);
    await d.press('E shkrova');
    await d.said('Kodi u vendos');
    await d.press('Ruaj kopjen tani');
    await d.said('Kopja u ruajt te');
    final market = copy('Market Demo').readAsBytesSync();
    expect(latin1.decode(market).contains('Oriz'), isFalse);
    d.step('kopja e tërë marketit me kodin e pronarit');

    /* ── Menaxheri dhe Financieri ── */
    final roles = {for (final r in await rows('/staff/roles')) r.s('name'): r.s('id')}, mark = DateTime.now().millisecondsSinceEpoch;
    for (final role in ['Menaxher', 'Financier']) {
      await api.call('/staff', body: {'fullName': 'Prova $role', 'username': '${role.toLowerCase()}$mark', 'password': 'nisja-1-2-3', 'active': true, 'allStores': true, 'storeIds': <String>[], 'roleIds': [roles[role]], 'granted': <String>[], 'denied': <String>[]});
    }
    for (final (role, sees, hidden) in [
      ('Menaxher', {'home': 'Shitjet sot', 'pos': 'Hyrje / dalje parash', 'sales': 'Historia e shitjeve', 'shifts': 'Turnet e arkës', 'products': 'Makarona 500g', 'stock': 'Minimumi', 'supply': 'Porositë', 'customers': 'Agim Berisha', 'finance': 'Pasqyra e fitimit', 'reports': 'Orët më të ngarkuara', 'audit': 'Historia e aktiviteteve', 'settings': 'Kjo pajisje'}, ['Punëtorët']),
      ('Financier', {'home': 'Shitjet sot', 'sales': 'Historia e shitjeve', 'shifts': 'Turnet e arkës', 'supply': 'Borxhi gjithsej', 'customers': 'Agim Berisha', 'finance': 'Pasqyra e fitimit', 'reports': 'Orët më të ngarkuara', 'settings': 'Kjo pajisje'}, ['Punëtorët', 'Arka', 'Produktet', 'Historia', 'Stoku']),
    ]) {
      final user = '${role.toLowerCase()}$mark';
      await d.tap(find.byTooltip('Dil'));
      await d.login(user, 'nisja-1-2-3');
      await d.wait(text('Zgjidhni fjalëkalimin tuaj'));
      await d.type('Fjalëkalimi aktual', 'nisja-1-2-3');
      await d.type('Fjalëkalimi i ri', 'dielli mbi mal');
      await d.type('Përsërite', 'dielli mbi mal');
      await d.press('Ndrysho fjalëkalimin');
      await d.said('Mirë se erdhe, Prova');
      await d.ready();
      final small = text('Menyja').evaluate().isNotEmpty;
      if (small) await d.tap(text('Menyja'));
      for (final h in hidden) {
        expect(find.descendant(of: small ? find.byType(ListTile) : find.ancestor(of: find.byType(Logo), matching: find.byType(ListView)), matching: text(h)), findsNothing, reason: '$role: $h');
      }
      if (find.byTooltip('Mbyll').evaluate().isNotEmpty) await d.tap(find.byTooltip('Mbyll'));
      for (final e in sees.entries) {
        await d.go(e.key);
        if (e.key == 'pos') await basket();
        await d.see(text(e.value));
        expect(find.textContaining('Nuk keni leje'), findsNothing, reason: '$role ${e.key}');
        d.step('$role: ${e.key}');
      }
      expect(find.text('Biznesi'), findsNothing); // cilësimet e biznesit
      if (role == 'Menaxher') {
        final sale = J.of(await api.call('/sales?from=${today(-3)}&to=${today()}')).l('rows').firstWhere((s) => s.s('methods') == 'cash' && s.n('returned') == 0);
        await d.go('sales');
        await d.tap(text('7 ditë'));
        await d.tap(text('#${sale.i('number')}'));
        await d.press('Kthim malli');
        await d.tap(d.button('Krejt').first);
        await d.type('Arsyeja', 'Prova');
        await d.tap(find.textContaining('Kthe '));
        await d.said('Kthimi u regjistrua');
        await d.shut();
      } else {
        await d.go('supply');
        await d.tap(text('Distributori Qendror'));
        await d.press('Regjistro pagesë');
        await d.type('Shuma', '10');
        await d.press('Regjistro pagesën');
        await d.said('Pagesa u regjistrua.');
        await d.shut();
      }
      d.step('$role: puna e vet');
    }

    /* ── Super Admin-i: kopjet dhe rikthimi ── */
    await d.tap(find.byTooltip('Dil'));
    await d.login('admin', 'prove-1234');
    await d.wait(text('Marketet'));
    await d.see(text('Kopjet rezervë të serverit'));
    pickDoc = (_) async => (name: 'k.kopje', bytes: market);
    await d.press('Rikthe nga kopja');
    await d.type('Kodi i kopjes', 'GABIM');
    await d.press('Rikthe');
    await d.said('Kodi nuk e hap kopjen');
    await d.type('Kodi i kopjes', code);
    await d.press('Rikthe');
    await d.said('ekziston në këtë server');
    await d.shot('45-rikthimi');
    await cancel();
    d.step('Super Admin-i: kopja hapet me kodin dhe nuk zëvendëson marketin ekzistues');
    await wire.cut();
    await usb.delete(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 14)));
}

// Pjesët që provat e tjera nuk i klikojnë: rolet te pjesët e reja, PDF e skanuar, faqja e dytë, dy skadenca,
// Excel me disa fletë, TVSH-ja te importi, adresa me dorë, pajisja e prishur, kamera te transferi.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/dates.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/lan.dart';
import 'package:marketetos/core/local.dart';
import 'package:marketetos/core/api.dart' show Api;
import 'package:marketetos/core/offline.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/files.dart';
import 'package:marketetos/scanner.dart';
import 'package:marketetos/shell.dart' as shell;
import 'package:marketetos/ui.dart' hide fail;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'drive.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('boshllëqet', (t) async {
    final cam = FakeCamera.on(), d = Drive(t), wire = Wire(), photo = File('test/fatura/foto.jpg').readAsBytesSync();
    Finder btn(String start) => find.byWidgetPredicate((w) => w is Btn && w.label.startsWith(start));
    void give(String name, Uint8List b) => pickDoc = (_) async => (name: name, bytes: b);
    Future<List<J>> rows(String path) async => J.list(await api.call(path));
    Future<void> out() async {
      await d.go('home');
      await d.tap(find.byTooltip('Dil'));
      if (find.text('Dil').hitTestable().evaluate().isNotEmpty && find.text('Kyçuni').evaluate().isEmpty) await d.tap(btn('Dil'));
      await d.wait(find.text('Kyçuni'));
    }

    // Te telefoni zgjedhja e faturës pyet: kamera apo skedar.
    Future<void> file() async {
      if (find.text('Zgjidh nga telefoni').evaluate().isNotEmpty) await d.press('Zgjidh nga telefoni');
    }

    await wire.plug();
    await d.start('127.0.0.1:${wire.port}', 'boshlleqe');

    /* ── Rolet: kush nuk ka të drejtë nuk i sheh pjesët e reja ── */
    await d.login('arketari', 'demo1234');
    await d.said('Mirë se erdhe');
    await d.ready();
    expect(session.can('supply.manage') || session.can('products.manage'), isFalse);
    await d.go('settings');
    await d.see(find.text('Rrjeti lokal'));
    expect(find.text('Lexo faturat nga foto në këtë pajisje'), findsNothing);
    for (final p in ['/products/import', '/supply/names?supplierId=${session.businessId}']) {
      await expectLater(api.call(p), throwsA(predicate((e) => '$e'.contains('leje'))), reason: p);
    }
    await out();
    await d.login('depoisti', 'demo1234');
    await d.said('Mirë se erdhe');
    await d.ready();
    await d.go('products');
    expect(find.text('Importo'), findsNothing, reason: 'depoisti nuk vendos çmime');
    d.step('rolet: arkëtari pa faturat dhe importin, depoisti pa importin');

    /* ── Depoisti: PDF e skanuar (foto brenda PDF-së), pastaj faqja e dytë ── */
    final scan = pw.Document()..addPage(pw.Page(pageFormat: PdfPageFormat.a4, margin: pw.EdgeInsets.zero, build: (_) => pw.Image(pw.MemoryImage(photo), fit: pw.BoxFit.contain)));
    await d.go('supply');
    give('skanuar.pdf', await scan.save());
    await d.press('Prano mall');
    await d.press('Lexo nga fatura (PDF ose foto)');
    await file();
    await d.press('Ndize');
    await d.wait(find.text('Kontrolloni faturën'), s: 60);
    await d.wait(find.textContaining('7 rreshta të lexuar'));
    d.step('PDF e skanuar lexohet si foto');
    give('faqja2.jpg', photo);
    await d.press('Shto faqen tjetër');
    await file();
    await d.wait(find.textContaining('14 rreshta të lexuar'), s: 60);
    d.step('faqja e dytë shtohet');
    await d.shut();

    /* ── I njëjti produkt me dy skadenca ── */
    await d.choose('Distributori', 'Distributori Qendror');
    await d.search('kos');
    await d.type('Sasia: Kos 500g', '10');
    await d.type('Çmimi i blerjes: Kos 500g', '0,64');
    expect(find.byTooltip('Skadencë tjetër: Kos 500g'), findsNothing);
    final date = find.byWidgetPredicate((w) => w is DateField && w.label == 'Skadenca: Kos 500g');
    t.widget<DateField>(date).onChanged(today(20));
    await d.tick(400);
    await d.tap(find.byTooltip('Skadencë tjetër: Kos 500g'));
    expect(date, findsNWidgets(2));
    t.widget<DateField>(date.last).onChanged(today(40));
    await d.tick(400);
    final kos = (await rows('/products?storeId=${session.store.s('id')}')).firstWhere((p) => p.s('name') == 'Kos 500g').n('qty');
    await d.press(t.widget<Btn>(btn('Prano, ')).label);
    await d.said('Malli u fut në stok');
    expect((await rows('/products?storeId=${session.store.s('id')}')).firstWhere((p) => p.s('name') == 'Kos 500g').n('qty'), kos + 11);
    final buy = J.of(await api.call('/supply/purchases/${(await rows('/supply/purchases')).first.s('id')}'));
    expect(buy.l('items').map((i) => i.s('expiryDate')).toSet(), {today(20), today(40)});
    d.step('dy skadenca për të njëjtin produkt');
    await out();

    /* ── Pronari: Excel me tri fleta, dhe çmimet pa TVSH ── */
    await d.login('pronari', 'demo1234');
    await d.said('Mirë se erdhe');
    await d.ready();
    String sheet(List<List<Object>> l) => '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>${[for (final r in l) '<row>${[for (final c in r) c is num ? '<c><v>$c</v></c>' : '<c t="inlineStr"><is><t>$c</t></is></c>'].join()}</row>'].join()}</sheetData></worksheet>';
    final z = Archive();
    void add(String n, String s) => z.addFile(ArchiveFile.bytes(n, utf8.encode(s)));
    add('xl/workbook.xml', '<workbook xmlns:r="r"><sheets>${[for (final (i, n) in ['Shënime', 'Artikujt', 'Artikujt 2'].indexed) '<sheet name="$n" sheetId="${i + 1}" r:id="r$i"/>'].join()}</sheets></workbook>');
    add('xl/_rels/workbook.xml.rels', '<Relationships>${[for (var i = 0; i < 3; i++) '<Relationship Id="r$i" Target="worksheets/s$i.xml"/>'].join()}</Relationships>');
    add('xl/worksheets/s0.xml', sheet([['Shënim', 'asgjë']]));
    add('xl/worksheets/s1.xml', sheet([['Emri', 'Çmimi i shitjes', 'TVSH'], ['Fleta një A', 2, 18], ['Fleta një B', 3, 8], ['Fleta një C', 1, 8]]));
    add('xl/worksheets/s2.xml', sheet([['Emri', 'Çmimi i shitjes', 'TVSH'], ['Fleta dy', 10, 18]]));
    give('disa.xlsx', Uint8List.fromList(ZipEncoder().encode(z)));
    await d.go('products');
    await d.press('Importo');
    await d.press('Zgjidh skedarin');
    await d.wait(find.textContaining('3 të reja'));
    await d.choose('Fleta', 'Artikujt 2 (2 rreshta)');
    await d.wait(find.textContaining('1 të reja'));
    await d.choose('Çmimi i shitjes në skedar', 'Pa TVSH');
    await d.wait(find.text('11,80 €'));
    await d.press('Importo 1 produkte');
    await d.said('1 të reja');
    expect((await rows('/products')).firstWhere((p) => p.s('name') == 'Fleta dy').n('salePrice'), 11.8);
    d.step('importi: fleta tjetër dhe çmimet pa TVSH');

    /* ── Kamera te transferi ── */
    await api.call('/settings/stores', body: {'name': 'Pika 2', 'active': true});
    await session.refresh();
    await d.tick(500);
    await d.go('stock');
    await d.tick(800);
    if (find.text('Transferi').evaluate().isEmpty) {
      session.setStore(session.stores.first.s('id'));
      await d.tick(800);
    }
    await d.tab('Transferi');
    await d.tap(find.byTooltip('Skano me kamerë'));
    await d.wait(find.byType(Scanner));
    cam.see('5449000000439');
    await d.tick(500);
    await d.press('Përfundo skanimin');
    await d.wait(find.text('Coca-Cola 1.5L'));
    d.step('transferi me kamerë');

    /* ── Rrjeti lokal: adresa e gabuar, fikja, pajisja e prishur ── */
    await d.go('settings');
    await d.press('Shto pajisje me adresë');
    await d.type('Adresa IP', 'arka2');
    await d.press('Shto');
    await d.said('Shkruani adresën IP');
    await d.type('Adresa IP', '10.255.255.1');
    await d.press('Shto');
    await d.wait(find.textContaining('Adresë e shtuar: 10.255.255.1'));
    await d.tap(find.descendant(of: find.ancestor(of: find.textContaining('10.255.255.1'), matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'Row')).first, matching: btn('Hiq')));
    expect(lan.manual, isEmpty);
    await d.check('Puno bashkë me pajisjet e tjera kur nuk ka server');
    await d.until(() => !lan.running, 'rrjeti nuk u fik');
    await d.check('Puno bashkë me pajisjet e tjera kur nuk ka server');
    await d.until(() => lan.running, 'rrjeti nuk u ndez');
    await lan.hello();

    final l2 = await Local.open(':memory:')
      ..set('server', 'http://127.0.0.1:1');
    l2
      ..setJson('lanKey:${session.businessId}', local.json('lanKey:${session.businessId}'))
      ..setCatalog(session.store.s('id'), await api.call('/pos/catalog?storeId=${session.store.s('id')}') as Map);
    final a2 = Api(l2)..user = 'x', o2 = Offline(l2, a2), n2 = Lan(l2, a2, o2);
    a2.online.value = false;
    await n2.start(session.businessId);
    n2.manual = ['127.0.0.1:${lan.port}'];
    await d.until(() => n2.near.isNotEmpty, 'pajisja e dytë nuk u gjet');
    final p = (await rows('/products?storeId=${session.store.s('id')}')).firstWhere((p) => p.s('name') == 'Oriz 1kg'), reg = J.of(l2.catalog(session.store.s('id'))).l('registers').firstWhere((r) => r.has('shiftId'));
    await o2.sell({'id': '00000000-0000-4000-8000-000000000777', 'registerId': reg.s('id'), 'shiftId': reg.s('shiftId'), 'soldBy': session.uid, 'soldAt': DateTime.now().toUtc().toIso8601String(), 'items': [{'productId': p.s('id'), 'qty': 3, 'unitPrice': p.n('salePrice'), 'discount': 0}], 'payments': [{'method': 'cash', 'amount': 5.55}]},
        businessId: session.businessId, userId: session.uid, userName: 'Arta', total: 5.55, clearCart: () {}, restoreCart: () {});
    await d.until(() => lan.stranded().isNotEmpty, 'shitja nuk arriti');
    await n2.stop();
    lan.peers.clear();
    await d.go('home');
    await d.go('settings');
    await d.press('Dërgo nga këtu');
    await d.press('Dërgo');
    await d.said('1 veprime u morën');
    await d.until(() => lan.stranded().isEmpty && offline.of(session.businessId).isEmpty, 'nuk u dërgua');
    expect((await rows('/products?storeId=${session.store.s('id')}')).firstWhere((x) => x.s('name') == 'Oriz 1kg').n('qty'), p.n('qty') - 3);
    d.step('adresa me dorë, fikja e rrjetit, puna e pajisjes së prishur');
    expect(shell.page.value, 'settings');
  });
}

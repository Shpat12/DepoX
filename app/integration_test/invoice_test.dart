// Fatura e furnizimit nga PDF dhe nga foto: leximi, lidhja e emrave, paketimi, kontrolli, dhe fotoja që pret internetin.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/dates.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/files.dart';
import 'package:marketetos/ui.dart' hide fail;
import 'package:pdf/widgets.dart' as pw;

import 'drive.dart';

String day(String iso) => iso.split('-').reversed.join('.');

Future<Uint8List> pdf(String no, List<List<String>> rows, String total) async {
  final d = pw.Document(), font = pw.Font.ttf(ByteData.sublistView(File('assets/fonts/Inter-Regular.ttf').readAsBytesSync()));
  d.addPage(pw.Page(theme: pw.ThemeData.withFont(base: font, bold: font), build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text('DEPO VERIU SH.P.K.'), pw.Text('Nr. fiskal: 600112233, Mitrovicë, tel. 044 555 666'), pw.Text('Faturë nr. $no'), pw.Text('Data: ${day(today(-4))}   Afati i pagesës: ${day(today(26))}'), pw.SizedBox(height: 12),
        pw.TableHelper.fromTextArray(headers: ['Shifra', 'Përshkrimi', 'Njm', 'Sasia', 'Çmimi pa TVSH', 'TVSH %', 'Vlera pa TVSH'], data: rows, cellAlignments: {3: pw.Alignment.centerRight, 4: pw.Alignment.centerRight, 5: pw.Alignment.centerRight, 6: pw.Alignment.centerRight}),
        pw.SizedBox(height: 10), pw.Text('Totali për pagesë: $total'),
      ])));
  return d.save();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('leximi i faturës', (t) async {
    final d = Drive(t), wire = Wire();
    Future<List<J>> rows(String path) async => J.list(await api.call(path));
    Future<J> product(String n) async => (await rows('/products?storeId=${session.store.s('id')}')).firstWhere((p) => p.s('name') == n);
    Future<void> read(String name, Uint8List b) async {
      pickDoc = (_) async => (name: name, bytes: b);
      await d.press('Prano mall');
      await d.press('Lexo nga fatura (PDF ose foto)');
    }

    final all = '/supply/purchases?from=2026-12-01&to=${today(1)}';
    Finder card(String label) => find.byWidgetPredicate((w) => w is Cell && w.label == label);
    Finder btn(String start) => find.byWidgetPredicate((w) => w is Btn && w.label.startsWith(start));

    await wire.plug();
    await d.start('127.0.0.1:${wire.port}', 'fatura');
    await d.login('pronari', 'demo1234');
    await d.said('Mirë se erdhe');
    await d.ready();
    await d.go('supply');

    /* ── PDF: pa asnjë model ── */
    final cola = await product('Coca-Cola 1.5L'), milk = await product('Qumësht 1L');
    await read('fatura.pdf', await pdf('V-100', [
      ['K-01', 'COCA COLA 1,5 L PET', 'karton', '4', '6,36', '18', '25,44'],
      ['K-02', 'Qumesht 1L', 'copë', '12', '0,85', '8', '10,20'],
      ['K-03', 'Caj frutash 20/1', 'copë', '5', '1,00', '18', '5,00'],
    ], '46,94'));
    await d.wait(find.text('Kontrolloni faturën'), s: 20);
    await d.wait(find.textContaining('3 rreshta të lexuar, të gjithë dalin, 1 pa produkt'));
    await d.shot('fatura-1');
    await d.press('Vazhdo te pranimi');
    await d.said('Zgjidhni');
    // Distributori nuk ekziston: krijohet nga koka e faturës.
    await d.choose('Distributori', '+ Distributor i ri');
    await d.wait(find.text('Personi kontaktues'));
    expect(t.widget<Txt>(find.byWidgetPredicate((w) => w is Txt && w.label == 'Nr. fiskal (NUI)')).c.text, '600112233');
    await d.press('Ruaj');
    await d.wait(find.text('Personi kontaktues'), gone: true);
    await d.type('Copë për njësi: COCA COLA 1,5 L PET', '6');
    await d.tap(btn('Zgjidh produktin'));
    await d.press('Krijo produkt të ri');
    await d.wait(find.text('Produkt i ri'));
    await d.type('Çmimi i shitjes', '1,60');
    await d.press('Ruaj');
    await d.wait(find.text('Produkt i ri'), gone: true);
    await d.press('Vazhdo te pranimi');
    await d.said('po hyn si «Coca-Cola 1.5L»');
    await d.press('Po, vazhdo');
    await d.wait(find.text('Kontrolloni faturën'), gone: true);
    expect(t.widget<Cell>(card('Sasia: Coca-Cola 1.5L')).value, '24');
    await d.type('Sasia: Qumësht 1L', '11'); // një copë mungon
    await d.shot('fatura-2');
    await d.tap(btn('Prano, '));
    await d.said('Malli u fut në stok');
    expect((await product('Coca-Cola 1.5L')).n('qty'), cola.n('qty') + 24);
    expect((await product('Qumësht 1L')).n('qty'), milk.n('qty') + 11);
    final buy = J.of(await api.call('/supply/purchases/${(await rows(all)).firstWhere((p) => p.s('invoiceNumber') == 'V-100').s('id')}'));
    expect((buy.s('invoiceDate'), buy.s('dueDate')), (today(-4), today(26)));
    expect(buy.l('items').firstWhere((i) => i.s('name') == 'Coca-Cola 1.5L').n('unitCost'), closeTo(6.36 * 1.18 / 6, .0001), reason: 'kartoni pa TVSH, copa me TVSH');
    expect(buy.s('note'), contains('Qumësht 1L: fatura 12, erdhën 11'));
    expect(buy.has('filename'), isTrue);
    d.step('PDF: distributori, paketimi, TVSH-ja, produkti i ri, sasia që erdhi');

    await read('fatura2.pdf', await pdf('V-101', [
      ['K-01', 'COCA COLA 1,5 L PET', 'karton', '2', '6,36', '18', '12,72'],
      ['K-03', 'Caj frutash 20/1', 'copë', '10', '1,00', '18', '10,00'],
    ], '26,81'));
    await d.wait(find.textContaining('2 rreshta të lexuar, të gjithë dalin.'), s: 20);
    await d.tick(800);
    expect(t.widget<Cell>(card('Copë për njësi: COCA COLA 1,5 L PET')).value, '6');
    expect(find.text('Propozim'), findsNothing);
    await d.press('Vazhdo te pranimi');
    await d.wait(find.text('Kontrolloni faturën'), gone: true);
    await d.shut();
    d.step('fatura e dytë: distributori, emrat dhe kartoni njihen vetë');

    /* ── Foto: modeli në pajisje ── */
    final photo = File('test/fatura/foto.jpg').readAsBytesSync();
    await read('foto.jpg', photo);
    await d.press('Ndize');
    await d.wait(find.text('Kontrolloni faturën'), s: 60);
    await d.wait(find.textContaining('7 rreshta të lexuar, 1 për kontroll, 1 pa produkt'));
    await d.shot('fatura-3');
    await d.choose('Distributori', 'Distributori Qendror');
    await d.see(find.textContaining('Kontrolloni numrat'));
    await d.shot('fatura-4');
    await d.type('Çmimi në faturë: Biskota 250g', '0,7867');
    await d.tap(find.byTooltip('Hiq: Produkt pa lidhje XQ'));
    await d.press('Vazhdo te pranimi');
    await d.press('Po, vazhdo');
    await d.wait(find.text('Kontrolloni faturën'), gone: true);
    d.step('foto: rreshti i kuq rregullohet, ai pa produkt hiqet');

    await wire.cut();
    await api.call('/info').then((_) {}, onError: (_) {});
    await d.tap(btn('Prano, '));
    final again = find.text('Po, vazhdo');
    if (again.evaluate().isNotEmpty) await d.press('Po, vazhdo');
    await d.said('Dërgohet kur të kthehet');
    expect(offline.files(session.businessId), 1);
    await wire.plug();
    await session.tick();
    await d.until(() => offline.files(session.businessId) == 0, 'fotoja nuk u ngarkua', s: 30);
    final late = J.of(await api.call('/supply/purchases/${(await rows(all)).firstWhere((p) => p.s('invoiceNumber') == 'RD-551').s('id')}'));
    expect(late.has('filename'), isTrue);
    expect(late.l('items').length, 6);
    d.step('pa internet: pranimi dhe fotoja presin, pastaj dërgohen vetë');

    await read('keq.pdf', Uint8List.fromList('%PDF-1.4 prishur'.codeUnits));
    await d.said('PDF-ja nuk u hap');
    d.step('PDF e prishur');
  });
}

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/invoice.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Fatura si PDF me tekst: [heads] me rreshtat, kolonat e numrave djathtas.
Future<Invoice> read(List<String> heads, List<List<String>> rows, {String total = '', List<String> top = const ['DEPO VERIU SH.P.K.', 'Nr. fiskal: 600112233, Rr. Agim Ramadani 12, tel. 044 555 666', 'Faturë nr. V-100', 'Data: 19.12.2026   Afati i pagesës: 18.01.2027'], bool border = true, double size = 9}) async {
  final font = pw.Font.ttf(ByteData.sublistView(File('assets/fonts/Inter-Regular.ttf').readAsBytesSync())), d = pw.Document();
  final right = {for (var i = 0; i < heads.length; i++) if (rows.isNotEmpty && RegExp(r'^[\d.,]+$').hasMatch(rows.first[i])) i: pw.Alignment.centerRight};
  d.addPage(pw.MultiPage(theme: pw.ThemeData.withFont(base: font, bold: font), build: (_) => [
        for (final t in top) pw.Text(t), pw.SizedBox(height: 12),
        pw.TableHelper.fromTextArray(headers: heads, data: rows, cellAlignments: right, border: border ? pw.TableBorder.all() : null, cellStyle: pw.TextStyle(fontSize: size), headerStyle: pw.TextStyle(fontSize: size - 1)),
        pw.SizedBox(height: 10), pw.Text(total),
      ]));
  final w = await pdfWords(await d.save());
  if (Platform.environment['SHOW'] != null) {
    for (final l in lines(w)) {
      // ignore: avoid_print
      print('y${l.first.y0.toStringAsFixed(1)} h${l.first.h.toStringAsFixed(1)} ' + l.map((w) => '${w.text}@${w.x0.round()}-${w.x1.round()}').join('  '));
    }
  }
  return readInvoice(w);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => Directory.systemTemp.path);
  List<Object?> num(InvoiceRow r) => [r.name, r.qty, r.price, r.value, r.ok];

  test('çmime pa TVSH, njësi, kod distributori', () async {
    final i = await read(['Shifra', 'Përshkrimi', 'Njm', 'Sasia', 'Çmimi pa TVSH', 'TVSH %', 'Vlera pa TVSH'], [
      ['K-01', 'COCA COLA 1,5 L PET', 'karton', '4', '6,36', '18', '25,44'], ['K-02', 'Qumesht 1L', 'copë', '12', '0,85', '8', '10,20'], ['K-03', 'Caj frutash 20/1', 'copë', '5', '1,00', '18', '5,00'],
    ], total: 'Totali për pagesë: 46,94');
    expect(i.rows.map(num), [['COCA COLA 1,5 L PET', 4, 6.36, 25.44, true], ['Qumesht 1L', 12, .85, 10.2, true], ['Caj frutash 20/1', 5, 1, 5, true]]);
    expect(i.rows.map((r) => (r.code, r.unit, r.vat)), [('K-01', 'karton', 18.0), ('K-02', 'copë', 8.0), ('K-03', 'copë', 18.0)]);
    expect((i.number, i.date, i.due, i.net, i.total, i.adds), ('V-100', '2026-12-19', '2027-01-18', true, 46.94, true));
    expect(i.taxes, ['600112233']);
  });

  test('emrat dhe titujt në dy rreshta', () async {
    for (final size in [11.0, 12.0]) {
      final i = await read(['Nr', 'Përshkrimi', 'Nj', 'Sas', 'Çmimi pa TVSH', 'TVSH %', 'Vlera pa TVSH'], [
        ['K1', 'COCA COLA 1,5 L PET me shtatë fjalë', 'kt', '4', '6,36', '18', '25,44'], ['K2', 'Qumesht 1L', 'cp', '12', '0,85', '8', '10,20'], ['K3', 'Caj frutash natyral 20/1 kuti', 'cp', '5', '1,00', '18', '5,00'], ['K4', 'Oriz', 'kg', '5', '2,00', '8', '10,00'],
      ], size: size);
      expect(i.rows.map(num), [['COCA COLA 1,5 L PET me shtatë fjalë', 4, 6.36, 25.44, true], ['Qumesht 1L', 12, .85, 10.2, true], ['Caj frutash natyral 20/1 kuti', 5, 1, 5, true], ['Oriz', 5, 2, 10, true]], reason: '$size');
      expect(i.rows.map((r) => r.vat), [18, 8, 18, 8]);
      expect(i.net, isTrue);
    }
  });

  test('titujt mungojnë ose janë të panjohur: vendos matematika', () async {
    final i = await read(['A', 'B', 'C', 'D'], [['Vaj luledielli 5L', '6', '7,60', '45,60'], ['Miell tip 500 25kg', '12', '11,91', '142,92'], ['Sheqer 1kg', '20', '0,93', '18,60'], ['Oriz 1kg', '7', '1,40', '9,80']], border: false);
    expect(i.rows.map(num), [['Vaj luledielli 5L', 6, 7.6, 45.6, true], ['Miell tip 500 25kg', 12, 11.91, 142.92, true], ['Sheqer 1kg', 20, .93, 18.6, true], ['Oriz 1kg', 7, 1.4, 9.8, true]]);
  });

  test('rabati, barkodi, vlera me TVSH, dhe rreshti që nuk del', () async {
    final i = await read(['Barkodi', 'Artikulli', 'Sasia', 'Çmimi', 'Rabati %', 'TVSH', 'Totali me TVSH'], [
      ['3830001000011', 'Qumësht 1L', '24', '0,92', '5', '8', '22,65'], ['5449000000439', 'Coca-Cola 1.5L', '12', '1,25', '10', '18', '15,93'], ['3830001000097', 'Oriz 1kg', '10', '1,40', '0', '8', '15,12'], ['3830001000080', 'Sheqer 1kg', '10', '0,93', '0', '8', '11,04'],
    ]);
    expect(i.rows.map((r) => (r.barcode, r.off, r.vat, r.ok)), [('3830001000011', 5.0, 8.0, true), ('5449000000439', 10.0, 18.0, true), ('3830001000097', 0.0, 8.0, true), ('3830001000080', 0.0, 8.0, false)]);
    expect(i.net, isTrue);
  });

  test('stili anglez i numrave, sasi me presje, dy faqe', () async {
    final rows = [for (var k = 1; k <= 60; k++) ['Produkt numer $k 500g', '${k % 9 + 1}.500', '1,2${k % 10}0.10', ((k % 9 + 1.5) * (1200.1 + k % 10 * 10)).toStringAsFixed(2).replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+\.)'), (m) => '${m[1]},')]];
    final i = await read(['Description', 'Qty', 'Price', 'Amount'], rows);
    expect(i.rows.length, 60);
    expect(i.rows.where((r) => !r.ok).map(num), isEmpty);
    expect(i.rows.first.price, 1210.1);
  });

  test('një rresht i vetëm, dhe faturë pa tabelë', () async {
    final i = await read(['Emërtimi', 'Sasia', 'Çmimi', 'Vlera'], [['Kos 500g', '10', '0,64', '6,40']]);
    expect(i.rows.map(num), [['Kos 500g', 10, .64, 6.4, true]]);
    expect((await read(['Shënim'], [['Pa mall']])).rows, isEmpty);
    expect(readInvoice(const []).rows, isEmpty);
  });

  test('emrat: masa e ndryshme është produkt tjetër', () {
    final p = J.list([for (final n in ['Coca-Cola 1.5L', 'Coca-Cola 0.5L', 'Qumësht 1L', 'Kos 500g', 'Vaj luledielli 1L']) {'id': n, 'name': n, 'barcodes': <String>[if (n == 'Kos 500g') '777777777777']}]);
    Match m(InvoiceRow r, [List<J> k = const [], List<J> c = const []]) => matchRow(r, p, known: k, codes: c);
    expect(m(InvoiceRow(name: 'COCA COLA 1,5 L PET')).product!.s('id'), 'Coca-Cola 1.5L');
    expect(m(InvoiceRow(name: 'Coca Cola 0.5l')).product!.s('id'), 'Coca-Cola 0.5L');
    expect(m(InvoiceRow(name: 'Coca Cola 2L')).product, isNull);
    expect(m(InvoiceRow(name: 'Qumesht 1 L')).sure, isFalse);
    expect(m(InvoiceRow(name: 'JOG. NATYRAL', barcode: '777777777777')), (product: p[3], factor: 1.0, sure: true));
    final k = J.list([{'name': nameKey('CC 1,5 PET'), 'productId': 'Coca-Cola 1.5L', 'factor': 6}]);
    expect(m(InvoiceRow(name: 'cc 1.5 pet'), k), (product: p[0], factor: 6.0, sure: true));
    expect(m(InvoiceRow(name: 'xx', code: 'K-9'), const [], J.list([{'supplierCode': 'K-9', 'productId': 'Qumësht 1L'}])).product!.s('id'), 'Qumësht 1L');
    expect([packHint(InvoiceRow(name: 'Uji 6x1.5L')), packHint(InvoiceRow(name: 'Kos 500g x12')), packHint(InvoiceRow(name: 'Uje', unit: 'karton')), packHint(InvoiceRow(name: 'Qumësht 1L', unit: 'copë'))], [6, 12, 0, null]);
  });
}

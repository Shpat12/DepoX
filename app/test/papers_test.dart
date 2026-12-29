// Letrat e bizneseve: teksti i detyrueshëm sipas ligjit del vërtet në PDF, edhe me shumë rreshta e faqe.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/api.dart' show Fail;
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/local.dart';
import 'package:marketetos/core/papers.dart';
import 'package:marketetos/core/people.dart';
import 'package:marketetos/core/print.dart';
import 'package:marketetos/core/table.dart';
import 'package:marketetos/core/tax.dart';

const out = String.fromEnvironment('OUT');
J invoice({String kind = 'invoice', int rows = 3, bool vat = true, bool monthly = false}) {
  final credit = kind == 'credit', s = credit ? -1 : 1;
  // Emri, sasia, çmimi pa TVSH, zbritja, vlera pa TVSH, norma, TVSH-ja, me TVSH: si do t'i nxirrte serveri.
  const goods = [('Kafe e bluar 500g', 20.0, 4.2373, 0.0, 84.75, 18, 15.25, 100.0), ('Qumësht 1L', 40.0, 1.1019, 0.0, 44.07, 8, 3.53, 47.6), ('Ujë 0,5L me emër shumë të gjatë që kalon në rreshtin tjetër', 48.0, 0.2966, 1.42, 12.82, 18, 2.3, 15.12)];
  final lines = [
    for (var i = 0; i < rows; i++)
      if (goods[i % 3] case final g)
        {'name': g.$1, 'unit': 'copë', 'qty': g.$2 * s, 'price': g.$3, 'discount': g.$4 * s, 'net': (vat ? g.$5 : g.$8) * s, 'vatRate': vat ? g.$6 : 0, 'vat': vat ? g.$7 * s : 0, 'total': g.$8 * s, if (monthly) ...{'day': '2026-12-0${i % 9 + 1}', 'delivery': 'D-2026-000${10 + i % 80}'}},
  ];
  return J.of(jsonDecode(jsonEncode({
    'kind': kind, 'number': kind == 'proforma' ? 'P-2026-00003' : '2026-00012', 'issued': '2026-12-29', 'vatRegistered': vat, 'user': 'Arta Berisha', if (kind != 'proforma') 'supplied': '2026-12-29', if (monthly) 'from': '2026-12-01',
    'seller': {'name': 'Market Demo SH.P.K.', 'brand': 'Market Demo', 'taxNumber': '810000000', if (vat) 'vatNumber': '330000000', 'address': 'Rr. Shembull 1, Prishtinë', 'phone': '044 000 000', 'bankName': 'Banka Shembull', 'bankAccount': '0000 0000 0000 0000'},
    'buyer': {'name': 'Kafe Bora SH.P.K.', 'taxNumber': '811111111', 'vatNumber': '331111111', 'address': 'Rr. Shembull 25, Prizren'},
    'lines': lines, 'rates': vat ? [{'rate': 8, 'net': 44.07 * s, 'vat': 3.53 * s}, {'rate': 18, 'net': 97.57 * s, 'vat': 17.55 * s}] : [{'rate': 0, 'net': 162.72, 'vat': 0}], 'net': 141.64 * s, 'vat': vat ? 21.08 * s : 0, 'total': 162.72 * rows / 3 * s,
    if (kind == 'invoice') 'payments': [{'method': 'credit', 'amount': 162.72}], if (kind == 'invoice') 'due': '2027-01-13', if (credit) 'reference': {'number': '2026-00007', 'issued': '2026-12-08'}, if (credit) 'reason': 'Malli i dëmtuar', if (kind == 'proforma') 'until': '2027-01-12',
  })));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<String> text(String name, Uint8List pdf) async {
    final dir = out.isEmpty ? await Directory.systemTemp.createTemp() : Directory(out), f = File('${dir.path}/$name.pdf');
    await f.writeAsBytes(pdf);
    final r = await Process.run('pdftotext', ['-layout', f.path, '-']);
    if (out.isEmpty) await dir.delete(recursive: true);
    return '${r.stdout}';
  }

  final has = Process.runSync('which', ['pdftotext']).exitCode == 0;
  test('fatura, nota e kreditit, profatura dhe fletëdërgesa kanë çka kërkon ligji', () async {
    final p = PrintService(await Local.open(':memory:'));
    void contains_(String t, List<String> l) {
      for (final x in l) {
        expect(t, contains(x));
      }
    }

    var t = await text('fatura', await p.docPdf(invoice(), 'b'));
    contains_(t, ['FATURË TATIMORE', '2026-00012', '29.12.2026', '810000000', '330000000', '811111111', '331111111', 'Rr. Shembull 1, Prishtinë', 'Rr. Shembull 25, Prizren', '4,2373', '1,42', '84,75', 'Baza me TVSH 8%', 'TVSH 18%', '162,72 €', 'transfer në bankë, deri më 13.01.2027', 'llogaria 0000']);
    expect(t, isNot(contains(kNotFiscal)));
    t = await text('kredit', await p.docPdf(invoice(kind: 'credit'), 'b'));
    contains_(t, ['FATURË KORRIGJUESE, NOTË KREDITI', '2026-00007, 08.12.2026', 'Malli i dëmtuar', '-20', '-84,75', '-162,72 €']);
    t = await text('profatura', await p.docPdf(invoice(kind: 'proforma'), 'b'));
    contains_(t, ['PROFATURË', 'P-2026-00003', 'Vlen deri më 12.01.2027', 'Nuk është faturë tatimore', kNotFiscal]);
    expect(t, isNot(contains('FATURË TATIMORE')));
    // Jo në TVSH: titulli dhe kolonat ndryshojnë.
    t = await text('pa-tvsh', await p.docPdf(invoice(vat: false), 'b'));
    contains_(t, ['Shitësi nuk është i regjistruar për TVSH']);
    expect(t, isNot(contains('TATIMORE')));
    expect(t, isNot(contains('TVSH %')));
    t = await text('muaji', await p.docPdf(invoice(rows: 90, monthly: true), 'b'));
    contains_(t, ['01.12.2026 deri 29.12.2026', 'D-2026-00010', 'Faqja 1 nga', 'Fletëdërgesa']);
    expect('Përshkrimi'.allMatches(t).length, greaterThan(2)); // koka e tabelës në çdo faqe
    final sale = J.of({'deliveryNo': 'D-2026-00031', 'soldAt': '2026-12-22T08:14:00Z', 'doc': 'monthly', 'items': [{'name': 'Vaj 1L', 'qty': 20.0, 'unit': 'copë'}, {'name': 'Miell 5kg', 'qty': 8.0, 'unit': 'copë'}]}), biz = J.of({'id': 'b', 'name': 'Market Demo', 'taxNumber': '810000000', 'address': 'Rr. Shembull 1, Prishtinë', 'phone': '044 000 000'}), buyer = J.of({'name': 'Restorant Dielli SH.P.K.', 'taxNumber': '812222222', 'address': 'Rr. Shembull 7, Prizren'});
    t = await text('fletedergesa', await p.deliveryPdf(sale, biz, buyer));
    contains_(t, ['FLETËDËRGESË', 'D-2026-00031', '20 copë', 'Dorëzoi', 'Pranoi', kNotFiscal, 'Nuk është faturë']);
    expect(p.deliveryLines(sale, biz, buyer).map((l) => l.left), containsAll(['FLETËDËRGESË', kNotFiscal, 'Vaj 1L']));
  }, skip: has ? false : 'pdftotext mungon');

  test('fatura A4 nuk del kurrë te printeri i kuponëve', () async {
    final db = await Local.open(':memory:'), p = PrintService(db);
    var printed = '';
    p.direct = (x, layout, name) => (printed = '${x.name} $name').isNotEmpty;
    p.printers = () async => [];
    expect(p.hasA4, isFalse);
    await expectLater(p.printDoc(invoice(), 'b'), throwsA(isA<Fail>()));
    expect(printed, '');
  });

  test('çmimi pa TVSH me katër shifra', () => expect([unitPrice(4.2373), unitPrice(1234.5), unitPrice(0.1)], ['4,2373', '1.234,5000', '0,1000']));

  test('NUI dhe numri i TVSH-së si te serveri', () {
    expect([for (final x in ['811111111', '81 111 1111', '600000000', '1234567890']) nuiProblem(x)], everyElement(isNull));
    expect([for (final x in ['', '81111111', '911111111', '8111111111', 'abc']) nuiProblem(x)], everyElement(isNotNull));
    expect((vatProblem('330000000'), vatProblem('810000000') != null), (null, true));
  });

  test('importi i bizneseve: NUI njihet, i gabuari dhe i dyfishti ndalen', () {
    final s = readTables(utf8.encode('Emri;NUI;Nr. TVSH;Adresa;Borxhi\nKafe Bora;811111111;331111111;Rr. A;10\nRestorant;123;;Rr. B;0\nHotel;812222222;;Rr. C;0\nHotel 2;812222222;;Rr. C;0\nAgimi;;;;5\nE vjetra;813333333;;;0\n')).first, m = guessPeople(s, 'customers');
    expect(m.cols, ['name', 'taxNumber', 'vatNumber', 'address', 'debt']);
    final l = readPeople(s, m, 'customers', [J({'name': 'Tjetër emër', 'taxNumber': '813333333'})]);
    expect((l[0].data['taxNumber'], l[0].error, l[0].data['address']), ('811111111', null, 'Rr. A'));
    expect(l[1].error, contains('NUI ka 9 shifra'));
    expect(l[3].error, contains('NUI përsëritet'));
    expect((l[4].error, l[4].data['taxNumber']), (null, null));
    expect(l[5].known, isTrue);
  });
}

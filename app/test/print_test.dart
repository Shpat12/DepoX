// Fatura: brenda letrës te çdo printer, logoja, reklama dhe printimi pa dritare.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:marketetos/core/api.dart' show Fail;
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/local.dart';
import 'package:marketetos/core/logo.dart';
import 'package:marketetos/core/print.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

const mm = PdfPageFormat.mm;
PdfPageFormat roll(double page, double left, double can) => PdfPageFormat(page * mm, 297 * mm, marginLeft: left * mm, marginRight: (page - left - can) * mm);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final sale = J({'number': 251, 'soldAt': '2026-12-25T17:42:00Z', 'cashier': 'Shqiponja', 'total': 7.8, 'tendered': 10.0, 'payments': [{'method': 'cash', 'amount': 7.8}], 'items': [{'name': 'Kafe Prince e bluar 200g', 'qty': 2, 'unit': 'copë', 'unitPrice': 3.9, 'discount': 0, 'total': 7.8, 'vatRate': 18}]});
  final biz = J({'id': 'b', 'name': 'Shqiponja', 'address': 'Davidovc', 'phone': '042 200 500', 'receiptFooter': 'Faleminderit për blerjen!'});

  test('teksti bie gjithmonë brenda pjesës që printohet', () {
    // Rasti i fotos: fleta 80 mm, por printeri shkruan vetëm 48 mm në mes.
    for (final (page, left, can) in [(80.0, 16.0, 48.0), (58.0, 5.0, 48.0), (80.0, 4.0, 72.0), (58.0, 0.0, 58.0), (76.0, 3.0, 70.0), (104.0, 2.0, 100.0)]) {
      for (final paper in [null, 58, 80]) {
        final p = placeOn(roll(page, left, can), paper: paper);
        expect(p.left / mm, greaterThanOrEqualTo(left), reason: '$page $left $can $paper');
        expect((p.left + p.width) / mm, lessThanOrEqualTo(left + can + .001), reason: '$page $left $can $paper');
        expect((p.left + p.width / 2) / mm, closeTo(left + can / 2, .01));
        expect(p.width / mm, greaterThan(40));
      }
    }
    // Printer i zakonshëm A4: shirit i ngushtë, jo sa e gjithë fleta.
    expect(placeOn(PdfPageFormat.a4).width / mm, closeTo(70, .01));
    expect(placeOn(PdfPageFormat.a4, paper: 58).width / mm, closeTo(46, .01));
    // Zhvendosja nuk e nxjerr nga fleta.
    expect((placeOn(roll(80, 4, 72), shift: 3).left - placeOn(roll(80, 4, 72)).left) / mm, closeTo(3, .01));
    final far = placeOn(roll(80, 4, 72), shift: 20);
    expect(far.left + far.width, lessThanOrEqualTo(80 * mm + .001));
    expect(placeOn(roll(80, 4, 72), shift: -20).left, 0);
  });

  test('reklama është në çdo faturë, e fundit', () {
    final l = receiptLines(sale, biz, null).map((l) => l.left).toList();
    expect(l.sublist(l.length - 3), ['MarketetOS', 'Program për markete', 'Tel. 043 505 299']);
    expect(l, contains('Ky dokument nuk është kupon fiskal'));
    expect(l, contains('Tel. 042 200 500'));
  });

  testWidgets('logoja: çdo foto bëhet e vogël, bardhë e zi, pa skaje', (t) async {
    await t.runAsync(() async {
      final big = img.Image(width: 1500, height: 900, numChannels: 4)..clear(img.ColorRgba8(0, 0, 0, 0));
      img.fillCircle(big, x: 700, y: 450, radius: 300, color: img.ColorRgba8(200, 20, 20, 255));
      final png = await makeLogo(img.encodePng(big)), p = img.decodePng(png)!;
      expect((p.width, p.height), (220, 220));
      expect(p.getPixel(1, 1).luminance, greaterThan(250)); // e tejdukshmja është e bardhë, jo e zezë
      expect(p.getPixel(110, 110).luminance, inInclusiveRange(50, 100));
      final wide = img.decodePng(await makeLogo(img.encodeJpg(img.Image(width: 2000, height: 200))))!;
      expect((wide.width, wide.height), (384, 38));
      final tiny = img.decodePng(await makeLogo(img.encodePng(img.Image(width: 3, height: 3))))!;
      expect(tiny.width >= 8 && tiny.height >= 8, isTrue);
      await expectLater(makeLogo(Uint8List.fromList([1, 2, 3])), throwsA(isA<Fail>()));
      await expectLater(makeLogo(img.encodePng(img.Image(width: 50, height: 50)..clear(img.ColorRgb8(255, 255, 255)))), throwsA(isA<Fail>()));
      final r = logoRaster(png, 384);
      expect(r.sublist(0, 8), [0x1D, 0x76, 0x30, 0, 28, 0, 220, 0]);
      expect(r.length, 8 + 28 * 220);
      final e = escPos(receiptLines(sale, biz, null, logo: png), cols: 32);
      expect(String.fromCharCodes(e), contains('\x1Dv0'));
    });
  });

  testWidgets('kompjuteri printon pa dritare te printeri i duhur', (t) async {
    await t.runAsync(() async {
      final db = await Local.open(':memory:'), p = PrintService(db), sent = <String>[];
      var list = const <Printer>[Printer(url: 'a', name: 'Zyra'), Printer(url: 'b', name: 'POS-58', isDefault: true)], ok = true;
      p
        ..printers = (() async => list)
        ..direct = (x, layout, name) async {
          expect((await layout(roll(80, 16, 48))).sublist(0, 4), '%PDF'.codeUnits);
          sent.add('${x.name}:$name');
          return ok;
        };
      await p.receipt(sale, biz, null);
      db.set('printer', 'a');
      await p.receipt(sale, biz, null);
      expect(sent, ['POS-58:Fatura', 'Zyra:Fatura']);
      db.set('printer', 'zhdukur');
      await expectLater(p.receipt(sale, biz, null), throwsA(isA<Fail>()));
      db.set('printer', null);
      ok = false;
      await expectLater(p.receipt(sale, biz, null), throwsA(isA<Fail>()));
      list = const [];
      await expectLater(p.receipt(sale, biz, null), throwsA(isA<Fail>().having((e) => e.message, 'teksti', contains('Nuk ka printer'))));

      if (Platform.environment['PDF_DIR'] case final d?) {
        final logo = File('$d/logo.png').existsSync() ? await makeLogo(File('$d/logo.png').readAsBytesSync()) : null;
        final lines = receiptLines(sale, biz, null, logo: logo);
        for (final (n, f) in [('58-ne-80', roll(80, 16, 48)), ('58', roll(58, 5, 48)), ('80', roll(80, 4, 72))]) {
          File('$d/$n.pdf').writeAsBytesSync(await p.linesPdf(lines, f));
        }
        db.set('paperText', 'l');
        File('$d/58-madhe.pdf').writeAsBytesSync(await p.linesPdf(lines, roll(58, 5, 48)));
      }
    });
  });
}

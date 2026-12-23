import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/api.dart' show Fail;
import 'package:marketetos/core/csv.dart';
import 'package:marketetos/core/import.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/table.dart';

Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));
Sheet text(String s) => readTables(bytes(s)).first;
ImportResult read(Sheet s, [List<J> old = const [], ImportMap? m]) => readImport(s, m ?? guess(s), old, vat: 18);

void main() {
  // MARKETETOS_TABELA: një dosje me skedarë të mëdhenj, e bërë jashtë projektit.
  final dir = Platform.environment['MARKETETOS_TABELA'] ?? 'test/tabela';
  final want = jsonDecode(File('$dir/p.json').readAsStringSync()) as List;
  for (final f in Directory(dir).listSync(recursive: true).whereType<File>().where((f) => !f.path.endsWith('p.json')).toList()..sort((a, b) => a.path.compareTo(b.path))) {
    test('${f.uri.pathSegments.last}: kolonat dhe rreshti i parë gjenden vetë, çdo produkt lexohet saktë', () {
      final t = Stopwatch()..start(), s = readTables(f.readAsBytesSync()).first, r = read(s);
      expect(r.bad.map((l) => '${l.row}: ${l.error}').take(3), isEmpty, reason: '${guess(s).json()}');
      expect(r.lines.length, want.length);
      for (final (i, w) in want.indexed) {
        final d = r.lines[i].data;
        expect([d['barcodes'], d['name'], d['category'], d['unit'], d['costPrice'], d['salePrice'], d['vatRate'], d['stock']], [[w[1]], w[2], w[3], w[4], w[5], w[6], w[7], w[8]], reason: 'rreshti ${i + 1}');
      }
      if (want.length > 1000) printOnFailure('${t.elapsedMilliseconds} ms');
      expect(t.elapsedMilliseconds, lessThan(8000));
    });
  }

  test('shembulli që japim', () {
    final d = read(text(csvTemplate)).lines.single.data;
    expect([d['name'], d['barcodes'], d['category'], d['unit'], d['salePrice'], d['costPrice'], d['vatRate'], d['minStock'], d['stock']], ['Qumësht 1L', ['3830001000011'], 'Bulmet', 'copë', 1.19, .92, 8, 24, 60]);
  });

  test('pa asnjë titull: kolonat gjenden nga të dhënat', () {
    final s = text('Programi X\n\n8690000000012;Qumësht 1L;Bulmet;0,92;1,19\n8690000000029;Kos 500g;Bulmet;0,64;0,89\n8690000000036;Coca Cola;Pije;1,25;1,70\n'), m = guess(s);
    expect([m.start, ...m.cols], [2, 'barcode', 'name', null, 'costPrice', 'salePrice']);
    expect(read(s).lines.first.data['salePrice'], 1.19);
  });

  test('numrat', () {
    double? n(Object? c, [bool dot = false]) => readNumber(c, dot: dot);
    expect([n('1.234,56'), n('1,234.56'), n('1,20 €'), n('1.19'), n('EUR 5'), n('12%'), n('-3'), n(2.5), n('0.500')], [1234.56, 1234.56, 1.2, 1.19, 5, 12, -3, 2.5, .5]);
    expect([n('1.250'), n('1.250', true), n('1,250'), n('1,250', true), n('1.250.000', true)], [1250, 1.25, 1.25, 1250, 1250000]);
    expect([n('abc'), n('1L'), n(''), n(null), n('.'), n('1-2')], everyElement(isNull));
    final unsure = text('Emri;Çmimi;Stoku\nA;1.250;3\nB;2.500;4');
    expect(usesDot(unsure, guess(unsure)), isNull, reason: 'pyetet përdoruesi');
    final dot = text('Emri;Çmimi;Stoku\nA;1.25;1.500\nB;2.50;4');
    expect(read(dot).lines.first.data['stock'], 1.5);
  });

  test('gabimet mbeten jashtë, me arsyen; të tjerat hyjnë', () {
    final s = text('Emri;Barkodi;Çmimi;Stoku;TVSH\nA;111;1,00;5;18\n;222;2;1;18\nC;111;3;1;18\nD;5,449E+12;3;1;18\nE;555;abc;1;18\nF;666;2;-4;18\nG;;4;1;x\nG;;4;1;8\nH;777;;1;8\nTOTALI;;55;;\n');
    final r = read(s);
    expect({for (final l in r.bad) l.row: l.error}, {
      3: 'Mungon emri', 4: 'Barkodi 111 përsëritet: është edhe te rreshti 2', 5: contains('prishur nga Excel'), 6: contains('nuk është numër'), 9: contains('Emri përsëritet'), 10: 'Mungon çmimi i shitjes',
    });
    expect(r.good.map((l) => l.data['name']), ['A', 'F', 'G']);
    expect(r.good[1].notes.single, contains('u mor si 0'));
    expect(r.good[2].notes.single, contains('nuk u kuptua'));
    final fixed = readImport(s, guess(s), const [], vat: 18, fixes: {3: {'name': 'B'}, 6: {'salePrice': '2,5'}}, without: {4});
    expect(fixed.lines.firstWhere((l) => l.row == 3).error, isNull);
    expect(fixed.lines.firstWhere((l) => l.row == 6).data['salePrice'], 2.5);
    expect(fixed.lines.any((l) => l.row == 4), isFalse);
  });

  test('produktet që ekzistojnë', () {
    final old = J.list([
      {'id': 'x', 'name': 'Uji', 'barcodes': ['0012345678905'], 'vatRate': 8}, {'id': 'y', 'name': 'Bukë', 'barcodes': <String>[]}, {'id': 'z', 'name': 'Vaj', 'barcodes': ['999999']},
    ]);
    final r = read(text('Emri;Barkodi;Çmimi pa TVSH\nUjë;012345678905;1\nbukë;;0,5\nVaj;888888;2\nI ri;;1'), old);
    expect(r.lines.map((l) => l.old?.s('id')), ['x', 'y', null, null]);
    expect(r.lines.map((l) => l.data['salePrice']), [1.08, .59, 2.36, 1.18], reason: 'TVSH-ja e produktit ose e biznesit');
    final prices = read(text('Barkodi;Çmimi\n0012345678905;3\n123456;4'), old);
    expect((prices.lines[0].error, prices.lines[1].error), (null, 'Mungon emri'));
  });

  test('disa barkode, norma si përqindje, titujt e përsëritur', () {
    final r = read(text('Emri;Barkodi;Çmimi;TVSH\nA;"111111, 222222";1;0,18\nEmri;Barkodi;Çmimi;TVSH\nB;0;1;0,08'));
    expect(r.lines.map((l) => (l.codes.length, l.data['vatRate'])), [(2, 18.0), (0, 8.0)]);
    expect(r.skipped, 1);
  });

  test('teksti: ndarësi, thonjëzat, kodimi', () {
    expect(text('Emri,Çmimi\n"Kafe, e bluar ""X""",2.5').rows[1], ['Kafe, e bluar "X"', '2.5']);
    expect(text('Emri;Cmimi\nMonitor 19";5\nTV 32";6').rows.map((r) => r.length), [2, 2, 2]);
    expect(text('Raporti, viti 2026, Prishtinë, Kosovë\nEmri;Çmimi\nA;1,20\nB;1,30\nC;1,40').rows[2], ['A', '1,20']);
    expect(text('sep=|\nA|1').rows.first, ['A', '1']);
    expect(readTables(Uint8List.fromList(latin1.encode('Emri;Çmimi\nDjathë;1'))).first.rows[1][0], 'Djathë');
  });

  test('skedarët që nuk hapen thonë pse', () {
    for (final (b, why) in [(bytes('%PDF-1.7'), 'PDF'), (Uint8List(0), 'bosh'), (Uint8List.fromList([0x50, 0x4b, 3, 4, 9, 9]), ''), (Uint8List.fromList([0xd0, 0xcf, 0x11, 0xe0, ...List.filled(600, 7)]), ''), (Uint8List.fromList(List.generate(500, (i) => i % 7)), ''), (bytes('<a>'), ''), (bytes('\n\n;;\n'), 'asnjë rresht')]) {
      expect(() => readTables(b), throwsA(isA<Fail>().having((f) => '$f', 'arsyeja', contains(why))));
    }
    final x = File('test/tabela/b.xls').readAsBytesSync();
    for (var i = 0; i < x.length; i += 37) {
      final cut = Uint8List.fromList(x)..[i] ^= 0xff;
      try {
        readTables(cut);
      } on Fail {
        // Çdo dëmtim jep ose tabelë, ose arsye: kurrë gabim tjetër.
      }
    }
  });
}

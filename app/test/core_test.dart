import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/api.dart';
import 'package:marketetos/core/barcode.dart';
import 'package:marketetos/core/csv.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/local.dart';
import 'package:marketetos/core/money.dart';
import 'package:marketetos/core/offline.dart';
import 'package:marketetos/core/print.dart';

/// Server i rremë: numëron thirrjet dhe përgjigjet sipas [reply].
class Fake {
  late HttpServer s;
  final calls = <(String, Map<String, dynamic>)>[];
  (int, Object) Function(String path, Map<String, dynamic> body) reply = (_, _) => (200, {'number': 7});
  Future<void> start() async {
    s = await HttpServer.bind('127.0.0.1', 0);
    s.listen((r) async {
      final body = jsonDecode(await utf8.decodeStream(r).then((t) => t.isEmpty ? '{}' : t)) as Map<String, dynamic>;
      calls.add((r.uri.path, body));
      final (code, data) = reply(r.uri.path, body);
      r.response
        ..statusCode = code
        ..write(jsonEncode(data));
      await r.response.close();
    });
  }
}

void main() {
  test('rrumbullakimi i linjës është gjysma-lart, si në server', () {
    expect(lineGross(1.99, 3), 597);
    expect(lineGross(6.9, 0.345), 238); // 2.3805
    expect(lineGross(0.5, 0.25), 13); // 0.125 → 0.13
    expect(lineGross(1.15, 1), 115);
    expect(costLine(3, 0.335), 101); // 1.005 → 1.01
  });

  test('numrat: leximi dhe shfaqja', () {
    expect(parseNum('1,50'), 1.5);
    expect(parseNum('1.234,56 €'), 1234.56);
    expect(parseNum('1,234.56'), 1234.56);
    expect(parseNum('-3'), -3);
    for (final x in ['', '12abc', '.', ',', '-', 'Infinity', '1e5']) {
      expect(parseNum(x), isNull, reason: x);
    }
    expect(money(1234567.5), '1.234.567,50 €');
    expect(money(-0.001), '0,00 €');
    expect(money(-12), '-12,00 €');
    expect([qty(1000), qty(1.25), qty(0), qty(10), qty(-2.5)], ['1.000', '1,25', '0', '10', '-2,5']);
    expect([numText(20), numText(1.19), numText(null)], ['20', '1,19', '']);
  });

  test('barkodet', () {
    expect(parseScale('2000101012504'), (scaleCode: '101', value: 1250));
    expect(parseScale('2000101012503'), isNull);
    expect(parseScale('5449000000439'), isNull);
    expect(parseScan('3*5449000000439'), (qty: 3.0, code: '5449000000439'));
    expect(parseScan('1,5 x kos'), (qty: 1.5, code: 'kos'));
    expect(parseScan('kos'), (qty: 1.0, code: 'kos'));
  });

  test('importi CSV', () {
    final p = readProducts(utf8.encode(csvTemplate));
    expect(p.single, {'name': 'Qumësht 1L', 'barcode': '3830001000011', 'category': 'Bulmet', 'unit': 'copë', 'salePrice': 1.19, 'costPrice': 0.92, 'vatRate': 8.0, 'minStock': 24.0, 'stock': 60.0});
    expect(readProducts(latin1.encode('Emri,Çmimi\n"Kafe, e bluar ""X""",2.5'))[0], {'name': 'Kafe, e bluar "X"', 'salePrice': 2.5});
    expect(() => readProducts(utf8.encode('Emri;Çmimi;Barkodi\nA;1;5,449E+12')), throwsA(isA<Fail>()));
    expect(() => readProducts(utf8.encode('Emri;Çmimi\nA;abc')), throwsA(isA<Fail>()));
    expect(() => readProducts(utf8.encode('x;y\n1;2')), throwsA(isA<Fail>()));
  });

  test('adresa e serverit', () {
    expect(Api.candidates(' market.shembull.com/ ').map((u) => '$u'), ['https://market.shembull.com']);
    expect(Api.candidates('192.168.1.10:8443').map((u) => '$u'), ['https://192.168.1.10:8443']);
    expect(Api.candidates('localhost:8080').map((u) => '$u'), ['http://localhost:8080', 'https://localhost:8080']);
    for (final x in ['', 'http://192.168.1.10', 'https://a:b@c.com']) {
      expect(() => Api.candidates(x), throwsA(isA<Fail>()), reason: x);
    }
  });

  group('radha pa internet', () {
    late Fake srv;
    late Local db;
    late Api api;
    late Offline q;
    setUp(() async {
      HttpOverrides.global = null; // flutter_test e bllokon rrjetin
      srv = Fake();
      await srv.start();
      db = await Local.open(':memory:');
      db.set('server', 'http://127.0.0.1:${srv.s.port}');
      api = Api(db);
      q = Offline(db, api);
    });
    tearDown(() => srv.s.close(force: true));
    Future<int?> sell(String id) {
      db.set('cart', '["$id"]');
      return q.sell({'id': id, 'soldAt': '2026-01-01T10:00:00Z'}, businessId: 'b', userName: 'A', total: 1, clearCart: () => db.set('cart', null), restoreCart: () => db.set('cart', '["$id"]'));
    }

    test('me lidhje: dërgohet menjëherë dhe nuk mbetet në radhë', () async {
      expect(await sell('1'), 7);
      expect(srv.calls.single.$2['offline'], false);
      expect(q.of('b'), isEmpty);
      expect(db.db.select('select * from queue'), isEmpty);
      expect(db.get('cart'), isNull);
    });

    test('pa lidhje: ruhet me renditje dhe dërgohet një herë kur kthehet serveri', () async {
      final port = srv.s.port;
      await srv.s.close(force: true);
      q.addShift(businessId: 'b', userName: 'A', payload: {'id': 's', 'openedAt': '2026-01-01T09:00:00Z'});
      expect(await sell('1'), isNull);
      expect(await sell('2'), isNull);
      expect(db.get('cart'), isNull);
      await q.sync('b');
      expect(q.of('b').map((i) => i.id), ['s', '1', '2']);
      // Aplikacioni rihapet: radha është ende aty.
      q = Offline(db, api);
      srv.s = await HttpServer.bind('127.0.0.1', port);
      srv.s.listen((r) async {
        srv.calls.add((r.uri.path, jsonDecode(await utf8.decodeStream(r)) as Map<String, dynamic>));
        r.response.statusCode = r.uri.path.endsWith('open') ? 409 : 200;
        r.response.write('{"number":1,"code":"conflict","message":"e hapur"}');
        await r.response.close();
      });
      await Future.wait([q.sync('b'), q.sync('b')]);
      expect(srv.calls.map((c) => c.$2['id']), ['s', '1', '2']);
      expect(srv.calls.last.$2['offline'], true);
      expect(q.of('b'), isEmpty);
    });

    test('refuzimi e kthen shportën; refuzimi gjatë dërgimit mbetet i dukshëm', () async {
      srv.reply = (_, _) => (409, {'code': 'price_changed', 'message': 'Çmimi ndryshoi'});
      await expectLater(sell('1'), throwsA(isA<ApiError>()));
      expect(db.get('cart'), '["1"]');
      expect(q.of('b'), isEmpty);
      api.online.value = false;
      expect(await sell('2'), isNull);
      await q.sync('b');
      expect(q.of('b').single.error, 'Çmimi ndryshoi');
      expect(q.waiting('b'), false);
      srv.reply = (_, _) => (200, {'number': 1});
      await q.sync('b', retryFailed: true);
      expect(q.of('b'), isEmpty);
    });

    test('sesioni i skaduar e ndal dërgimin pa e shënuar si gabim', () async {
      api.online.value = false;
      await sell('1');
      srv.reply = (_, _) => (401, {'code': 'unauthorized', 'message': 'x'});
      await q.sync('b');
      expect(q.of('b').single.error, isNull);
      expect(q.of('tjeter'), isEmpty);
    });
  });

  group('printimi', () {
    final sale = J({'number': 12, 'soldAt': '2026-01-01T10:00:00Z', 'cashier': 'Arta', 'total': 2.0, 'tendered': 5.0, 'payments': [{'method': 'cash', 'amount': 2.0}], 'items': [{'name': 'Bukë e bardhë me fara shumë të gjata dhe një emër që nuk mbaron', 'qty': 2.0, 'unit': 'copë', 'unitPrice': 1.1, 'discount': 0.2, 'total': 2.0, 'vatRate': 8.0}]});
    final biz = J({'name': 'Marketi Çlirimi', 'vatRegistered': true, 'receiptFooter': 'Faleminderit!'});
    String text(List<int> b) => String.fromCharCodes(b);

    test('ESC/POS: faqja e kodit, gjerësia, prerja dhe sirtari', () {
      for (final cols in [48, 32]) {
        final b = escPos(receiptLines(sale, biz, null), cols: cols, drawer: true);
        expect(b.sublist(0, 5), [0x1B, 0x40, 0x1B, 0x74, 19]);
        expect(text(b), contains('\x1Bp\x00'));
        expect(b.sublist(b.length - 4), [0x1D, 0x56, 66, 0]);
        final plain = text(b).replaceAll(RegExp('\x1B[@]|\x1B[tadE].|\x1D!.|\x1Bp...|\x1DV..', dotAll: true), '');
        for (final l in plain.split('\n')) {
          expect(l.length, lessThanOrEqualTo(cols), reason: l);
        }
        expect(plain, contains('Kusuri'));
        expect(text(b), contains(text(cp858('3,00 €'))));
      }
      expect(cp858('ëç€Ë'), [0x89, 0x87, 0xD5, 0xD3]);
      expect(cp858('你'), [0x3F]);
    });

    test('dërgimi te printeri në rrjet dhe gabimi kur mungon', () async {
      final db = await Local.open(':memory:');
      final got = BytesBuilder();
      final s = await ServerSocket.bind('127.0.0.1', 0);
      s.listen((c) => c.listen(got.add, onDone: c.destroy));
      db
        ..set('printMode', 'net')
        ..set('printerIp', '127.0.0.1:${s.port}')
        ..setFlag('drawer', true);
      await PrintService(db).receipt(sale, biz, null, drawer: true);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(text(got.toBytes()), allOf(contains('Nr. 12'), contains('\x1Bp')));
      await s.close();
      await expectLater(PrintService(db).receipt(sale, biz, null), throwsA(isA<Fail>()));
    });

    testWidgets('PDF i kuponit dhe i etiketave', (t) async {
      await t.runAsync(() async {
        final p = PrintService(await Local.open(':memory:'));
        final a = await p.linesPdf(receiptLines(sale, biz, null));
        final b = await p.labelsPdf([J({'name': 'Qumësht', 'salePrice': 1.19, 'unit': 'copë', 'barcodes': ['3830001000011']}), J({'name': 'Mollë', 'salePrice': 1.0, 'unit': 'kg', 'barcodes': <String>[]}), J({'name': 'X', 'salePrice': 1.0, 'unit': 'kg', 'barcodes': ['ABC-1']})]);
        expect([text(a.sublist(0, 4)), text(b.sublist(0, 4))], ['%PDF', '%PDF']);
        if (Platform.environment['PDF_DIR'] case final d?) {
          File('$d/kupon.pdf').writeAsBytesSync(a);
          File('$d/etiketa.pdf').writeAsBytesSync(b);
        }
      });
    });
  });
}

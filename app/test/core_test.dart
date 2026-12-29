import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/api.dart';
import 'package:marketetos/core/barcode.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/local.dart';
import 'package:marketetos/core/money.dart';
import 'package:marketetos/core/offline.dart';
import 'package:marketetos/core/print.dart';

/// Server i rremë: numëron thirrjet dhe përgjigjet sipas [reply].
class Fake {
  Future<void> Function()? wait;
  late HttpServer s;
  final calls = <(String, Map<String, dynamic>)>[];
  final heads = <(String?, String?, String?)>[];
  (int, Object) Function(String path, Map<String, dynamic> body) reply = (_, _) => (200, {'number': 7});
  Future<void> start() async {
    s = await HttpServer.bind('127.0.0.1', 0);
    listen();
  }

  void listen() {
    s.listen((r) async {
      await wait?.call();
      final body = jsonDecode(await utf8.decodeStream(r).then((t) => t.isEmpty ? '{}' : t)) as Map<String, dynamic>;
      calls.add((r.uri.path, body));
      heads.add((r.headers.value('Idempotency-Key'), r.headers.value('Happened-At'), r.headers.value('Authorization')));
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

  test('kodi i mbajtur para kamerës shtohet vetëm një herë', () {
    final g = ScanGate(), t = DateTime(2026);
    DateTime at(int ms) => t.add(Duration(milliseconds: ms));
    expect([for (var i = 0; i < 40; i++) g.take('A', at(i * 250))].where((x) => x).length, 1, reason: '10 sekonda para kamerës');
    expect(g.take('B', at(9800)), isTrue);
    expect(g.take('A', at(10000)), isFalse, reason: 'dy kode bashkë në pamje');
    expect(g.take('A', at(11600)), isTrue, reason: 'u largua dhe u kthye');
    expect((twinCode('012345678905'), twinCode('0012345678905'), twinCode('5449000000439'), twinCode('123')), ('0012345678905', '012345678905', null, null));
  });

  test('adresa e serverit', () {
    expect(Api.candidates(' market.shembull.com/ ').map((u) => '$u'), ['https://market.shembull.com']);
    expect(Api.candidates('192.168.1.10:8443').map((u) => '$u'), ['https://192.168.1.10:8443']);
    expect(Api.candidates('localhost:8080').map((u) => '$u'), ['http://localhost:8080', 'https://localhost:8080']);
    for (final x in ['', 'http://192.168.1.10', 'https://a:b@c.com']) {
      expect(() => Api.candidates(x), throwsA(isA<Fail>()), reason: x);
    }
  });

  test('dy adresa: rrjeti lokal kur bie interneti, dhe anasjelltas', () async {
    HttpOverrides.global = null;
    final wan = Fake(), lan = Fake(), db = await Local.open(':memory:');
    await wan.start();
    await lan.start();
    const both = <String, Object?>{};
    for (final f in [wan, lan]) {
      f.reply = (path, _) => path.endsWith('/info') ? (200, {'app': 'marketetos', 'api': 1, 'level': kLevel}) : (200, both);
    }
    final w = 'http://127.0.0.1:${wan.s.port}', l = 'http://127.0.0.1:${lan.s.port}';
    db.set('server', w);
    final api = Api(db);
    await api.learn();
    expect(api.ways.length, 1, reason: 'serveri nuk ka adresë lokale');
    db.setJson('lan', {'url': l});
    await api.prefer();
    expect((api.base, api.inside), (l, true));
    // Pajisja del nga marketi.
    final port = lan.s.port;
    await lan.s.close(force: true);
    await api.call('/products');
    expect((api.base, api.online.value), (w, true));
    // Bie interneti, por pajisja është në market.
    lan.s = await HttpServer.bind('127.0.0.1', port);
    lan.listen();
    await wan.s.close(force: true);
    await expectLater(api.call('/customers', body: {}), throwsA(isA<NetworkError>()), reason: 'pa çelës nuk dërgohet dy herë');
    expect((api.base, api.online.value), (l, true));
    await api.call('/customers', body: {}, key: 'k');
    expect(lan.calls.where((c) => c.$1 == '/api/customers').length, 1);
    expect(Api(db).base, l, reason: 'mbahet mend pas rihapjes');
    await lan.s.close(force: true);
    await expectLater(api.call('/products'), throwsA(isA<NetworkError>()));
    expect(api.online.value, isFalse);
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
    void unplug() {
      api
        ..base = 'http://127.0.0.1:1'
        ..online.value = false;
    }

    void plug() => api.base = 'http://127.0.0.1:${srv.s.port}';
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
        r.response.write('{"number":1,"id":"s"}');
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

    Future<Map<String, dynamic>?> act(String kind, String path, {String user = 'u', String? key}) =>
        q.send(kind, 'Veprim', path, {'x': 1, 'note': 'n'}, businessId: 'b', userId: user, userName: 'Arta', key: key);

    test('veprimet e tjera: çelësi i njëjtë, koha e vërtetë dhe hyrja e atij që i bëri', () async {
      api
        ..token = 'A'
        ..user = 'u';
      expect(await act('act', '/expenses', key: 'k1'), {'number': 7});
      expect(srv.heads.single, ('k1', null, 'Bearer A'));
      api.online.value = false;
      var shown = false;
      expect(await q.send('act', 'Shpenzim', '/expenses', {}, businessId: 'b', userId: 'u', userName: 'Arta', key: 'k2', queued: () => shown = true), isNull);
      expect(shown, true);
      final at = q.of('b').single.createdAt;
      // Punonjësi tjetër kyçet: veprimi i Artës dërgohet me hyrjen e saj, ose pret derisa ajo të kyçet.
      api
        ..token = 'B'
        ..user = 'v';
      await q.sync('b');
      expect([q.of('b').length, q.waiting('b')], [1, false]);
      q.tokenOf = (id) => id == 'u' ? 'A' : null;
      await q.sync('b');
      expect(srv.heads.last, ('k2', at, 'Bearer A'));
      expect(q.of('b'), isEmpty);
      // Hyrja e saj ka skaduar: harrohet, dhe arka e tjetrit nuk bllokohet.
      api.online.value = false;
      await act('act', '/expenses');
      srv.reply = (_, _) => (401, {'code': 'unauthorized', 'message': 'x'});
      q.expired = (id) => q.tokenOf = (_) => null;
      await q.sync('b');
      expect([q.of('b').length, q.waiting('b')], [1, false]);
    });

    test('hapja, shitja dhe mbyllja pa internet i bashkohen turnit që u hap ndërkohë', () async {
      unplug();
      q.addShift(businessId: 'b', userId: 'u', userName: 'A', payload: {'id': 'turni-im', 'registerId': 'r', 'openedAt': '2026-01-01T09:00:00Z'});
      final cat = {'registers': [{'id': 'r', 'shiftId': null}, {'id': 'r2', 'shiftId': 'z'}]};
      expect((q.overlay(cat, 'b')['registers'] as List).map((r) => (r as Map)['shiftId']), ['turni-im', 'z']);
      await q.sell({'id': 'sh', 'shiftId': 'turni-im', 'soldAt': '2026-01-01T10:00:00Z'}, businessId: 'b', userName: 'A', total: 1, clearCart: () {}, restoreCart: () {});
      await act('close', '/shifts/turni-im/close');
      expect((q.overlay(cat, 'b')['registers'] as List).map((r) => (r as Map)['shiftId']), [null, 'z']);
      plug();
      srv.reply = (p, _) => (200, p.endsWith('open') ? {'id': 'turni-tjeter'} : {'number': 1});
      await q.sync('b');
      expect(srv.calls.map((c) => c.$1), ['/api/shifts/open', '/api/sales', '/api/shifts/turni-tjeter/close']);
      expect(srv.calls.first.$2['join'], true);
      expect(srv.calls[1].$2['shiftId'], 'turni-tjeter');
      expect(q.of('b'), isEmpty);
    });

    test('biznesi i krijuar pa internet nga dy arka bëhet një: fatura shkon te ai që ekziston', () async {
      unplug();
      await q.send('buyer', 'Biznes i ri', '/pos/buyers', {'id': 'im', 'taxNumber': '811111111'}, businessId: 'b', userId: 'u', userName: 'A', key: 'im');
      await q.sell({'id': 'sh', 'customerId': 'im', 'doc': 'invoice', 'soldAt': '2026-01-01T10:00:00Z'}, businessId: 'b', userName: 'A', total: 1, clearCart: () {}, restoreCart: () {});
      plug();
      srv.reply = (p, _) => (200, p.endsWith('buyers') ? {'id': 'ekziston', 'known': true} : {'number': 1});
      await q.sync('b');
      expect(srv.calls.last.$2['customerId'], 'ekziston');
      // Edhe shitja që niset pas dërgimit, kur arka ende e mban blerësin e vet.
      Map? told;
      await q.sell({'id': 'sh2', 'customerId': 'ekziston', 'soldAt': '2026-01-01T11:00:00Z'}, businessId: 'b', userName: 'A', total: 1, clearCart: () {}, restoreCart: () {}, served: (r) => told = r);
      expect(told?['number'], 1);
      expect(q.of('b'), isEmpty);
    });

    test('çka hyn gjatë një dërgimi niset pas tij, dhe «Dërgo tani» nuk mbaron para se ta dërgojë', () async {
      unplug();
      await sell('1');
      plug();
      final gate = Completer<void>();
      var first = true;
      srv.wait = () async {
        if (first) {
          first = false;
          await gate.future;
        }
      };
      final a = q.sync('b');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      api.online.value = false; // shitja e dytë hyn në radhë ndërsa e para ende po dërgohet
      await sell('2');
      api.online.value = true;
      final b = q.sync('b');
      gate.complete();
      await Future.wait([a, b]);
      expect(q.of('b'), isEmpty);
      expect(srv.calls.length, 2);
    });

    test('veprimi i refuzuar hiqet me dorë, shitja jo', () async {
      api.user = 'u';
      unplug();
      await act('act', '/expenses');
      await sell('1');
      plug();
      srv.reply = (_, _) => (400, {'code': 'bad_request', 'message': 'Jo'});
      await q.sync('b');
      for (final i in q.of('b')) {
        q.drop(i);
      }
      expect(q.of('b').single.kind, 'sale');
    });

    test('faqet e lexuara shihen pa internet, veçmas për secilin përdorues', () async {
      api.user = 'u';
      srv.reply = (_, _) => (200, [{'id': 'p', 'qty': 5}]);
      expect((await api.read('/products')).at, isNull);
      await srv.s.close(force: true);
      final r = await api.read('/products');
      expect(r.data, [{'id': 'p', 'qty': 5}]);
      expect(r.at, isNotNull);
      db.patchCached('u', (p) => p == '/products', (l) => [{...(l as List).first as Map, 'qty': 3}]);
      expect((await api.read('/products')).data, [{'id': 'p', 'qty': 3}]);
      api.user = 'v';
      await expectLater(api.read('/products'), throwsA(isA<NetworkError>()));
    });

    test('databaza e versionit të parë merr tabelat e reja pa humbur radhën', () async {
      final d = await Directory.systemTemp.createTemp('mos'), f = '${d.path}/v1.db';
      var l = await Local.open(f);
      l.db.execute('drop table cache; alter table queue drop column user_id; alter table queue drop column title');
      l.db.execute("insert into queue (id, business_id, user_name, kind, path, payload, created_at) values ('1', 'b', 'A', 'sale', '/sales', '{}', '2026-01-01T10:00:00Z')");
      l.db.userVersion = 1;
      l.db.close();
      l = await Local.open(f);
      expect(Offline(l, Api(l)).of('b').single.id, '1');
      l.setCached('u', '/x', '1');
      l.db.close();
      await d.delete(recursive: true);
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

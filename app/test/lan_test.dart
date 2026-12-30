import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/api.dart';
import 'package:marketetos/core/lan.dart';
import 'package:marketetos/core/local.dart';
import 'package:marketetos/core/offline.dart';

/// Një server i vogël: ruan veprimet që merr dhe jep stokun sipas tyre.
class Server {
  HttpServer? s;
  int port = 0;
  final done = <String, String>{}; // id → rruga
  double stock = 100, debt = 10;
  String? refuse;
  final lost = <String>[];

  /// Numërimi i fundit: çka ndodhi para tij është përfshirë, edhe kur arrin më vonë. Njësoj si te StockService.
  String counted = '';
  final moves = <(String, num)>[];
  void move(String at, num by) {
    moves.add((at, by));
    if (at.compareTo(counted) > 0) stock += by;
  }

  /// Për simulimin: çmimi me kohën e vet, produktet e reja (numri → sasia) dhe turni i secilës arkë.
  (double, String) price = (1.0, '');
  final fresh = <String, double>{};
  final shifts = <String, String?>{'r1': null, 'r2': 's2'};
  Future<void> up() async {
    s = await HttpServer.bind('127.0.0.1', port);
    port = s!.port;
    s!.listen((r) async {
      final text = await utf8.decodeStream(r), b = text.isEmpty ? const {} : jsonDecode(text) as Map, path = r.uri.path.substring(4), id = '${b['id'] ?? r.headers.value('Idempotency-Key')}';
      Object out = {'ok': true};
      var code = 200;
      if (path == '/lan/known') {
        out = [for (final i in b['ids'] as List) if (done.containsKey(i)) i];
      } else if (path == '/pos/catalog') {
        out = catalog();
      } else if (path == '/products' && r.method == 'GET') {
        out = catalog()['products']!;
      } else if (r.method == 'POST') {
        if (refuse != null && path.contains(refuse!)) {
          (code, out) = (400, {'code': 'x', 'message': 'Jo'});
        } else if (path.endsWith('/close') && done[id] == null && !shifts.containsValue(path.split('/')[2])) {
          (code, out) = (404, {'code': 'x', 'message': 'Turni nuk ekziston'});
        } else if (done[id] == null) {
          done[id] = path;
          final when = b['soldAt'] ?? r.headers.value('Happened-At') ?? '';
          for (final i in b['items'] as List? ?? const []) {
            final p = (i as Map)['productId'], n = (i['qty'] ?? i['counted']) as num;
            if (path == '/stock/inventory' && '$when'.compareTo(counted) < 0) {
              // Më i ri ka mbërritur tashmë.
            } else if (path == '/stock/inventory') {
              counted = '$when';
              stock = n.toDouble() + moves.where((m) => m.$1.compareTo(counted) > 0).fold(0.0, (a, m) => a + m.$2);
            } else if (p == 'p') {
              move('$when', -n);
            } else {
              if (!fresh.containsKey(p)) lost.add('shitje e $p para se të krijohej');
              fresh['$p'] = (fresh[p] ?? 0) - n;
            }
          }
          final at = r.headers.value('Happened-At') ?? '';
          if (path == '/products/p/price' && at.compareTo(price.$2) > 0) price = ((b['salePrice'] as num).toDouble(), at);
          if (path == '/products') fresh['${b['id']}'] = (b['initialStock'] as num).toDouble();
          if (path == '/shifts/open') {
            // Si te serveri i vërtetë: hapja e dytë i bashkohet turnit të hapur.
            if (shifts[b['registerId']] case final open?) {
              out = {'id': open};
            } else {
              shifts['${b['registerId']}'] = id;
              out = {'id': id};
            }
          }
          if (path.endsWith('/close')) shifts.updateAll((k, v) => v == path.split('/')[2] ? null : v);
          for (final p in b['payments'] as List? ?? const []) {
            if ((p as Map)['method'] == 'credit') debt += p['amount'] as num;
          }
          if (path == '/stock/adjust') move('$when', b['qty'] as num);
          if (path != '/shifts/open') out = {'id': id, 'number': done.length};
        } else {
          out = {'id': id, 'number': 1, 'duplicate': true};
        }
      }
      r.response
        ..statusCode = code
        ..write(jsonEncode(out));
      await r.response.close();
    });
  }

  Future<void> down() async {
    await s?.close(force: true);
    s = null;
  }

  Map<String, dynamic> catalog() => {
        'products': [{'id': 'p', 'name': 'Kos', 'qty': stock, 'salePrice': price.$1, 'barcodes': <String>[]}, for (final e in fresh.entries) {'id': e.key, 'name': e.key, 'qty': e.value, 'salePrice': 2.0, 'barcodes': <String>[]}],
        'customers': [{'id': 'c', 'name': 'Agim', 'balance': debt}],
        'registers': [{'id': 'r1', 'name': 'Arka 1', 'shiftId': shifts['r1']}, {'id': 'r2', 'name': 'Arka 2', 'shiftId': shifts['r2']}],
      };
}

class Device {
  Device(this.name, this.local, this.api, this.offline, this.lan);
  final String name;
  final Local local;
  final Api api;
  final Offline offline;
  final Lan lan;
  static Future<Device> make(String name, Server srv, {String key = 'k', bool on = true}) async {
    final local = await Local.open(':memory:');
    local
      ..set('server', 'http://127.0.0.1:${srv.port}')
      ..setJson('lanKey:b', {'key': base64Encode(utf8.encode(key.padRight(32, '.')))});
    final api = Api(local)..user = 'u', offline = Offline(local, api), lan = Lan(local, api, offline), d = Device(name, local, api, offline, lan);
    await d.fetch();
    if (on) await lan.start('b');
    return d;
  }

  Future<void> fetch() async {
    final c = await api.call('/pos/catalog?storeId=m') as Map;
    local.setCatalog('m', c, fresh: true);
    await api.call('/products?storeId=m');
  }

  Map get _cat => local.catalog('m') as Map;
  double get price => ((_cat['products'] as List).first as Map)['salePrice'] as double;
  Map<String, double> get fresh => {for (final p in (_cat['products'] as List).skip(1)) (p as Map)['id'] as String: (p['qty'] as num).toDouble()};
  double get stock => ((_cat['products'] as List).first as Map)['qty'] as double;
  double get debt => (((_cat['customers'] as List).first as Map)['balance'] as num).toDouble();
  Object? shift(String r) => ((_cat['registers'] as List).firstWhere((x) => (x as Map)['id'] == r) as Map)['shiftId'];
  int _n = 0;
  Future<int?> sell(double qty, {double credit = 0, String register = 'r2', String product = 'p'}) => offline.sell(
        {'id': '$name-${_n++}', 'registerId': register, 'shiftId': 's2', 'soldAt': DateTime.now().toUtc().toIso8601String(), 'customerId': credit > 0 ? 'c' : null, 'items': [{'productId': product, 'qty': qty, 'unitPrice': 1.0}], 'payments': [{'method': credit > 0 ? 'credit' : 'cash', 'amount': qty}]},
        businessId: 'b', userId: 'u', userName: name, total: qty, clearCart: () {}, restoreCart: () {},
      );
  void knows(List<Device> l) => lan.manual = [for (final d in l) if (d != this) '127.0.0.1:${d.lan.port}'];
}

Future<void> until(bool Function() ok, String what, {int s = 15}) async {
  for (var i = 0; i < s * 20; i++) {
    if (ok()) return;
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  fail(what);
}

void main() {
  HttpOverrides.global = null;
  late Server srv;
  final all = <Device>[];
  Future<Device> device(String n, {String key = 'k'}) async {
    HttpOverrides.global = null;
    final d = await Device.make(n, srv, key: key);
    all.add(d);
    return d;
  }

  setUp(() async {
    HttpOverrides.global = null;
    srv = Server();
    await srv.up();
  });
  tearDown(() async {
    for (final d in all) {
      await d.lan.stop();
    }
    all.clear();
    await srv.down();
  });

  test('tri pajisje pa server: stoku dhe borxhi janë të njëjtë; një fiket në mes; serveri i merr të gjitha një herë', () async {
    final a = await device('A'), b = await device('B'), c = await device('C');
    for (final d in all) {
      d.knows(all);
    }
    await until(() => a.lan.near.length == 2 && b.lan.near.length == 2 && c.lan.near.length == 2, 'nuk u gjetën');
    await srv.down();
    await a.sell(2);
    await b.sell(3);
    await c.sell(5, credit: 5);
    // Kopja e vetë pajisjes ndryshohet nga faqja e arkës; këtu shikohen të tjerat.
    await until(() => a.stock == 92 && b.stock == 93 && c.stock == 95, 'stoku: ${a.stock} ${b.stock} ${c.stock}');
    expect((a.debt, b.debt, c.debt), (15, 15, 10));
    // A fiket. Shitja e saj arriti te B dhe C; ato vazhdojnë pa pritur.
    await a.lan.stop();
    await b.sell(10);
    await until(() => c.stock == 85, 'C nuk e mori shitjen e B-së');
    // D vjen më vonë dhe merr gjithçka nga B, edhe punën e A-së që është e fikur.
    await srv.up();
    final d = await device('D');
    await srv.down();
    d.api.online.value = false;
    d.lan.manual = ['127.0.0.1:${b.lan.port}'];
    await until(() => d.stock == 80, 'D: ${d.stock}');

    await srv.up();
    for (final x in [b, c]) {
      x.api.online.value = true;
      await x.offline.sync('b');
    }
    // A ende nuk ka dërguar: kopja e re nga serveri merr edhe shitjen e saj.
    expect(srv.stock, 82);
    await b.fetch();
    expect(b.stock, 80, reason: 'serveri 82, pa 2 të A-së që pret');
    await a.lan.start('b');
    a.api.online.value = true;
    await a.offline.sync('b');
    await b.fetch();
    await d.fetch();
    expect((srv.stock, b.stock, d.stock), (80, 80, 80), reason: 'asgjë dy herë');
    expect(srv.done.length, 4);
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('arka e hapur te njëra shihet te tjetra; mbyllja e saj pret hapjen', () async {
    final a = await device('A'), b = await device('B');
    a.knows(all);
    await until(() => b.lan.near.length == 1, 'nuk u gjetën');
    await srv.down();
    a.api.online.value = b.api.online.value = false;
    a.offline.addShift(businessId: 'b', userId: 'u', userName: 'Arta', payload: {'id': 'turni-ri', 'registerId': 'r1', 'openingFloat': 0, 'openedAt': DateTime.now().toUtc().toIso8601String()});
    await until(() => b.shift('r1') == 'turni-ri', 'arka nuk u hap te B');
    await b.offline.send('close', 'Mbyllje', '/shifts/turni-ri/close', {'countedCash': 5}, businessId: 'b', userId: 'u', userName: 'Blerim', key: 'mbyllja');
    await until(() => a.shift('r1') == null, 'arka nuk u mbyll te A');
    await srv.up();
    b.api.online.value = true;
    await b.offline.sync('b');
    expect(b.offline.of('b').single.error, isNull, reason: 'pret hapjen nga A, nuk është gabim');
    a.api.online.value = true;
    await a.offline.sync('b');
    await until(() => b.lan.stranded().isEmpty, 'B nuk e mori vesh');
    await b.offline.sync('b');
    expect(b.offline.of('b'), isEmpty);
    expect(srv.done.keys, containsAllInOrder(['turni-ri', 'mbyllja']));
  });

  test('veprimi i refuzuar kthehet te të gjithë', () async {
    final a = await device('A'), b = await device('B');
    a.knows(all);
    await until(() => b.lan.near.length == 1, 'nuk u gjetën');
    await srv.down();
    a.api.online.value = b.api.online.value = false;
    await a.offline.send('act', 'Stoku', '/stock/adjust', {'productId': 'p', 'qty': 7}, businessId: 'b', userId: 'u', userName: 'A', key: 'k1', queued: () => a.offline.note('s', {'p': 7.0}, 'm'));
    await until(() => b.stock == 107, 'B: ${b.stock}');
    srv.refuse = 'adjust';
    await srv.up();
    a.api.online.value = true;
    await a.offline.sync('b');
    await until(() => b.stock == 100, 'nuk u kthye: ${b.stock}');
  });

  test('pajisja që u prish: puna e arkës dërgohet nga një tjetër', () async {
    final a = await device('A'), b = await device('B');
    a.knows(all);
    await until(() => b.lan.near.length == 1, 'nuk u gjetën');
    await srv.down();
    await a.sell(4);
    await until(() => b.stock == 96, 'B: ${b.stock}');
    await a.lan.stop();
    await srv.up();
    b.api.online.value = true;
    final lost = b.lan.stranded().single;
    expect(lost.jobs.length, 1);
    expect(b.lan.adopt(lost.id), 1);
    await b.offline.sync('b');
    expect((srv.stock, srv.done.length, b.lan.stranded().length), (96, 1, 0));
    // Pajisja u rregullua dhe e dërgon edhe vetë.
    a.api.online.value = true;
    await a.offline.sync('b');
    expect((srv.stock, srv.done.length, a.offline.of('b').length), (96, 1, 0));
  });

  test('pa çelës nuk flitet, dhe mbeturinat nuk e prishin', () async {
    final a = await device('A'), b = await device('B', key: 'tjeter');
    a.knows(all);
    b.knows(all);
    await srv.down();
    await a.sell(1);
    final h = HttpClient();
    for (final body in [utf8.encode('{}'), List.filled(3000, 7), <int>[]]) {
      final q = await h.post('127.0.0.1', a.lan.port, '/');
      q.add(body);
      final r = await q.close();
      expect(await r.fold(0, (n, p) => n + p.length), 0, reason: 'asnjë shkronjë përgjigje');
    }
    final g = await (await h.get('127.0.0.1', a.lan.port, '/')).close();
    expect(await g.fold(0, (n, p) => n + p.length), 0);
    await Future<void>.delayed(const Duration(seconds: 2));
    expect((a.lan.near.length, b.lan.near.length, b.stock), (0, 0, 100));
    // Çelësi i mëparshëm pranohet gjatë ndërrimit.
    b.local.setJson('lanKey:b', {'key': base64Encode(utf8.encode('i ri'.padRight(32, '.'))), 'previous': base64Encode(utf8.encode('k'.padRight(32, '.')))});
    await b.lan.stop();
    await b.lan.start('b');
    a.lan.manual = ['127.0.0.1:${b.lan.port}'];
    await until(() => b.stock == 99, 'çelësi i vjetër: ${b.stock}');
  });

  test('dikush në mes: mesazhi i përsëritur dhe i ndryshuar nuk ndryshon asgjë', () async {
    final a = await device('A'), b = await device('B'), h = HttpClient(), seen = <List<int>>[];
    // Ndërmjetësi i kalon mesazhet dhe i ruan.
    final spy = await HttpServer.bind('127.0.0.1', 0);
    spy.listen((r) async {
      final body = await r.fold<List<int>>([], (x, y) => x..addAll(y));
      seen.add(body);
      final q = await h.post('127.0.0.1', b.lan.port, '/');
      q.add(body);
      r.response.add(await (await q.close()).fold<List<int>>([], (x, y) => x..addAll(y)));
      await r.response.close();
    });
    a.lan.manual = ['127.0.0.1:${spy.port}'];
    await srv.down();
    await a.sell(4);
    await until(() => b.stock == 96, 'B: ${b.stock}');
    expect(seen.any((m) => latin1.decode(m).contains('sale')), isFalse, reason: 'asgjë e lexueshme');
    Future<int> again(List<int> m) async {
      final q = await h.post('127.0.0.1', b.lan.port, '/');
      q.add(m);
      return (await q.close()).fold<int>(0, (n, p) => n + p.length);
    }

    for (final m in [...seen]) {
      await again(m);
      expect(await again([...m]..[m.length ~/ 2] ^= 1), 0, reason: 'i ndryshuar: pa përgjigje');
    }
    expect(b.stock, 96);
    try {
      expect(await again(List.filled((4 << 20) + 10, 1)), 0);
    } on Exception {
      // Lidhja u mbyll para fundit: po aq mirë.
    }
    expect(b.lan.running, isTrue);
    await spy.close(force: true);
  });

  test('ndryshimet mbi një kopje', () {
    final c = {'products': [{'id': 'p', 'qty': 5.0, 'salePrice': 1.0}], 'customers': [{'id': 'c', 'balance': 1.1}], 'registers': [{'id': 'r', 'shiftId': null}]};
    final r = over('/pos/catalog?storeId=m', c, [{'s': {'m': {'p': -2}, 'x': {'p': -50}}, 'd': {'c': 2.2}}, {'c': {'m': {'p': 9}}}, {'s': {'m': {'p': -1}}}, {'p': {'p': 1.5}}, {'t': {'id': 'r', 'shift': 's', 'at': 'z', 'by': 'A'}}, {'n': {'id': 'q', 'name': 'I ri', 'salePrice': 2.0}, 's': {'m': {'q': 4}}}]) as Map;
    expect(r['products'], [{'id': 'p', 'qty': 8.0, 'salePrice': 1.5}, {'id': 'q', 'name': 'I ri', 'salePrice': 2.0, 'qty': 4.0}]);
    expect(((r['customers'] as List).first as Map)['balance'], 3.3);
    expect(((r['registers'] as List).first as Map)['shiftId'], 's');
    final same = <Object>[];
    expect(identical(over('/expenses', same, [{'s': {}}]), same), isTrue);
  });
}

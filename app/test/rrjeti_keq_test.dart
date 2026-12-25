// Rrjet i keq mes pajisjeve dhe serverit të vërtetë: i ngadaltë, me përgjigje që humbin, kërkesa të prera, 503 dhe lidhje «pa internet».
// Kërkohet: asnjë shitje e humbur ose e dyfishtë, dhe arka të mos e presë rrjetin.
//   SERVER=localhost:8080 FARA=1 flutter test test/rrjeti_keq_test.dart     (server demo; pa SERVER nuk ekzekutohet)
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/api.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/local.dart';
import 'package:marketetos/core/offline.dart';
import 'package:uuid/uuid.dart';

/// Rruga deri te serveri; [mode] vendoset për çdo kërkesë.
class Road {
  Road(this.server, this.mode);
  final String server;
  String Function() mode;
  late ServerSocket s;
  final hits = <String, int>{};
  Future<void> up() async {
    s = await ServerSocket.bind('127.0.0.1', 0);
    s.listen((a) async {
      final to = server.split(':');
      final Socket b;
      try {
        b = await Socket.connect(to[0], int.parse(to[1]));
      } catch (_) {
        return a.destroy();
      }
      var now = 'mirë';
      Future<void> slow = Future.value();
      void kill() {
        a.destroy();
        b.destroy();
      }

      unawaited(a.done.catchError((_) {}));
      unawaited(b.done.catchError((_) {}));
      a.listen((d) {
        now = mode();
        hits[now] = (hits[now] ?? 0) + 1;
        switch (now) {
          case 'pa kërkesë':
            kill();
          case 'gjysma':
            b.add(d.sublist(0, d.length ~/ 2));
            Timer(const Duration(milliseconds: 20), kill);
          case '503':
            a.add('HTTP/1.1 503 x\r\nContent-Length: 0\r\n\r\n'.codeUnits);
          case 'heshtje':
            break;
          case 'ngadalë':
            Timer(const Duration(milliseconds: 1500), () => b.add(d));
          default:
            b.add(d);
        }
      }, onDone: b.destroy, onError: (_) => b.destroy());
      b.listen((d) {
        if (now == 'pa përgjigje') return kill(); // serveri e kreu, pajisja nuk e di
        if (now == 'ngadalë') {
          // Rreth 16 KB në sekondë, si një lidhje e dobët.
          for (var i = 0; i < d.length; i += 4096) {
            final part = d.sublist(i, min(i + 4096, d.length));
            slow = slow.then((_) => Future<void>.delayed(const Duration(milliseconds: 250))).then((_) => a.add(part)).catchError((_) {});
          }
          return;
        }
        a.add(d);
      }, onDone: a.destroy, onError: (_) => a.destroy());
    }, onError: (_) {});
  }
}

void main() {
  final server = Platform.environment['SERVER'], seed = int.parse(Platform.environment['FARA'] ?? '1');
  late Local home;
  late Api boss;
  late J cat, till;
  late String token, store, business, uid;
  setUp(() async {
    HttpOverrides.global = null;
    home = await Local.open(':memory:')..set('server', 'http://$server');
    boss = Api(home);
    boss.setToken(token = J.of(await boss.call('/auth/login', body: {'username': 'pronari', 'password': 'demo1234'})).s('token'));
    final me = J.of(await boss.call('/auth/me'));
    (uid, business, store) = (me.s('id'), me.j('business').s('id'), me.l('stores').first.s('id'));
    cat = J.of(await boss.call('/pos/catalog?storeId=$store'));
    till = cat.l('registers').firstWhere((r) => r.has('shiftId'));
  });
  Future<(Offline, Api)> device(Road road) async {
    final l = await Local.open(':memory:')..set('server', 'http://127.0.0.1:${road.s.port}');
    final a = Api(l)..user = uid..setToken(token);
    return (Offline(l, a), a);
  }

  Future<int?> sell(Offline o, J p, int qty) => o.sell({
        'id': const Uuid().v4(), 'registerId': till.s('id'), 'shiftId': till.s('shiftId'), 'soldBy': uid, 'soldAt': DateTime.now().toUtc().toIso8601String(),
        'items': [{'productId': p.s('id'), 'qty': qty, 'unitPrice': p.n('salePrice'), 'discount': 0}], 'payments': [{'method': 'cash', 'amount': (p.n('salePrice') * qty * 100).round() / 100}],
      }, businessId: business, userId: uid, userName: 'Prova', total: p.n('salePrice') * qty, clearCart: () {}, restoreCart: () {});
  Future<Map<String, double>> stock() async => {for (final p in J.of(await boss.call('/pos/catalog?storeId=$store')).l('products')) p.s('id'): p.n('qty')};
  Future<int> sales() async => J.of(J.of(await boss.call('/sales')).m['totals']).i('count');
  final skip = server == null ? 'Vendosni SERVER' : false;

  test('asgjë nuk humbet dhe asgjë nuk dyfishohet', () async {
    final r = Random(seed), road = Road(server!, () => 'mirë'), before = await stock(), count = await sales(), items = cat.l('products').where((p) => p.s('unit') == 'copë' && p.n('qty') > 20).take(6).toList();
    await road.up();
    const bad = ['ngadalë', 'pa kërkesë', 'pa përgjigje', 'pa përgjigje', 'gjysma', '503', 'mirë', 'mirë', 'mirë', 'mirë'];
    road.mode = () => bad[r.nextInt(bad.length)];
    final sold = <String, double>{}, all = [for (var i = 0; i < 10; i++) await device(road)];
    var n = 0, actions = 0;
    await Future.wait([
      for (final (o, a) in all) () async {
        for (var k = 0; k < 12; k++) {
          final p = items[r.nextInt(items.length)], q = 1 + r.nextInt(3);
          sold[p.s('id')] = (sold[p.s('id')] ?? 0) + q;
          if (r.nextInt(4) == 0) {
            await o.send('act', 'Dëmtim', '/stock/adjust', {'storeId': store, 'productId': p.s('id'), 'type': 'waste', 'qty': -q, 'note': 'prova'}, businessId: business, userId: uid, userName: 'Prova');
            actions++;
          } else {
            await sell(o, p, q);
            n++;
          }
          if (r.nextInt(3) == 0) a.online.value = true; // si kontrolli çdo 15 sekonda
        }
      }(),
    ]);
    final waiting = all.fold(0, (s, x) => s + x.$1.of(business).length);
    for (var i = 0; i < 60 && all.any((x) => x.$1.of(business).isNotEmpty); i++) {
      if (i == 8) road.mode = () => 'mirë';
      await Future.wait([for (final (o, _) in all) o.sync(business)]);
    }
    final after = await stock();
    expect([for (final (o, _) in all) ...o.of(business).map((i) => '${i.title} ${i.error}')], isEmpty);
    expect({for (final e in sold.entries) e.key: before[e.key]! - after[e.key]!}, sold);
    expect(await sales() - count, n);
    // ignore: avoid_print
    print('$n shitje dhe $actions dëmtime nga 10 pajisje, $waiting prisnin në fund; rruga: ${road.hits}');
  }, skip: skip, timeout: const Timeout(Duration(minutes: 6)));

  test('arka nuk e pret rrjetin', () async {
    final road = Road(server!, () => 'mirë'), p = cat.l('products').firstWhere((p) => p.s('unit') == 'copë' && p.n('qty') > 20);
    await road.up();
    final (o, a) = await device(road);
    final said = <String>[];
    Future<double> time(String what, Future<void> Function() f) async {
      final t = Stopwatch()..start();
      await f();
      said.add('$what: ${(t.elapsedMilliseconds / 1000).toStringAsFixed(1)} s');
      return t.elapsedMilliseconds / 1000;
    }

    final slowest = <double>[await time('rrjet i mirë', () => sell(o, p, 1))];
    road.mode = () => 'ngadalë';
    slowest.add(await time('rrjet i ngadaltë', () => sell(o, p, 1)));
    road.mode = () => 'heshtje';
    slowest.add(await time('Wi-Fi pa internet, shitja e parë', () => sell(o, p, 1)));
    for (var i = 0; i < 3; i++) {
      slowest.add(await time('Wi-Fi pa internet, tjetra', () => sell(o, p, 1)));
    }
    // Kthehet i ngadaltë, me shumë shitje në radhë: klienti i radhës nuk i pret ato.
    a.online.value = false;
    for (var i = 0; i < 12; i++) {
      await sell(o, p, 1);
    }
    a.online.value = true;
    road.mode = () => 'ngadalë';
    slowest.add(await time('kthehet i ngadaltë me ${o.of(business).length} në radhë', () => sell(o, p, 1)));
    // ignore: avoid_print
    print(said.join('\n'));
    road.mode = () => 'mirë';
    for (var i = 0; i < 40 && o.of(business).isNotEmpty; i++) {
      a.online.value = true;
      await o.sync(business);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(o.of(business), isEmpty);
    expect(slowest.reduce(max), lessThan(6));
  }, skip: skip, timeout: const Timeout(Duration(minutes: 6)));
}

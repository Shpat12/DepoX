// Gjithçka njëherësh mbi serverin e vërtetë: disa markete, secili me disa rrjete Wi-Fi të keqe, arka që shesin, fiken, ndizen dhe
// kalojnë nga një rrjet te tjetri, internet i ngadaltë, me humbje, i heshtur ose i shkëputur.
//   python3 simulimi/markete.py http://localhost:8080 3 9 /tmp/m.json   (server demo i sapokrijuar)
//   SERVER=localhost:8080 MARKETE=/tmp/m.json SEKONDA=60 FARA=1 flutter test test/gjithcka_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/api.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/lan.dart';
import 'package:marketetos/core/local.dart';
import 'package:marketetos/core/offline.dart';
import 'package:uuid/uuid.dart';

import 'rrjeti_keq_test.dart' show Road;

/// Një Wi-Fi: rruga deri te serveri dhe rrjeti mes pajisjeve prishen veçmas.
class Wifi {
  Wifi(String server, this.r) {
    road = Road(server, () => switch (state) {
          'me humbje' => const ['mirë', 'ngadalë', 'pa kërkesë', 'pa përgjigje', 'gjysma', '503'][r.nextInt(6)],
          'ngadalë' => 'ngadalë', 'i heshtur' => 'heshtje', 'pa internet' || 'pa Wi-Fi' => 'pa kërkesë', _ => 'mirë',
        });
  }
  final Random r;
  late final Road road;
  String state = 'mirë';
}

class Market {
  Market(this.m);
  final J m;
  final wifis = <Wifi>[];
  final tills = <Till>[];
  final sold = <String, double>{}, debt = <String, double>{};
  int sales = 0, other = 0;
  double money = 0;
}

class Till {
  Till(this.market, this.name, this.local, this.api, this.offline, this.lan, this.wifi, this.register, this.shift);
  final Market market;
  final String name, register, shift;
  final Local local;
  final Api api;
  final Offline offline;
  final Lan lan;
  Wifi wifi;
  bool on = true;
  String get business => market.m.s('business');
  String get store => market.m.s('store');
  void join(Wifi w) {
    wifi = w;
    api.base = 'http://127.0.0.1:${w.road.s.port}';
    local.set('server', api.base);
  }

  Future<void> fetch() async => local.setCatalog(store, await api.call('/pos/catalog?storeId=$store') as Map, fresh: true);

  /// Si `session.tick`: kontrolli i rregullt i aplikacionit.
  bool _busy = false;
  int _n = 0;
  Future<void> tick() async {
    if (_busy || !on) return;
    _busy = true;
    try {
      if (!api.online.value) await api.call('/auth/me');
      if (offline.waiting(business)) await offline.sync(business);
      if (_n++ % 3 == 0) {
        await lan.hello();
        await fetch();
      }
    } on Exception {
      // Pa lidhje: provohet përsëri.
    } finally {
      _busy = false;
    }
  }
}

void main() {
  final server = Platform.environment['SERVER'], file = Platform.environment['MARKETE'], secs = int.parse(Platform.environment['SEKONDA'] ?? '60'), seed = int.parse(Platform.environment['FARA'] ?? '1');
  test('disa markete, disa Wi-Fi, gjithçka e keqe njëherësh', () async {
    HttpOverrides.global = null;
    final r = Random(seed), markets = [for (final m in jsonDecode(File(file!).readAsStringSync()) as List) Market(J.of(m))], where = <int, Wifi>{}, seen = <String, int>{}, waits = <int>[];
    void did(String k) => seen[k] = (seen[k] ?? 0) + 1;
    for (final (mi, m) in markets.indexed) {
      for (var w = 0; w < 3; w++) {
        final x = Wifi(server!, r);
        await x.road.up();
        m.wifis.add(x);
      }
      for (final (i, g) in m.m.l('registers').indexed) {
        final w = m.wifis[i % 3], l = await Local.open(':memory:')..set('server', 'http://127.0.0.1:${w.road.s.port}');
        final a = Api(l)..user = m.m.s('user')..setToken(m.m.s('token')), o = Offline(l, a), n = Lan(l, a, o)..user = 'M$mi-$i', t = Till(m, 'M$mi-$i', l, a, o, n, w, g.s('id'), g.s('shift'));
        await a.call('/devices/${l.vault.id}', method: 'PUT', body: {'name': t.name, 'secret': l.vault.secret});
        n.http
          ..idleTimeout = Duration.zero
          ..connectionFactory = (u, _, _) async {
            final to = where[u.port];
            if (to != t.wifi || t.wifi.state == 'pa Wi-Fi') throw const SocketException('rrjet tjetër');
            if (t.wifi.state == 'me humbje' && r.nextInt(3) == 0) throw const SocketException('humbi');
            if (t.wifi.state == 'ngadalë') await Future<void>.delayed(Duration(milliseconds: r.nextInt(400)));
            return Socket.startConnect(u.host, u.port);
          };
        await t.fetch();
        await n.start(t.business);
        where[n.port] = w;
        await n.hello();
        m.tills.add(t);
      }
    }
    final all = [for (final m in markets) ...m.tills], end = DateTime.now().add(Duration(seconds: secs));
    bool open() => DateTime.now().isBefore(end);
    Future<void> rest(int lo, int hi) => Future<void>.delayed(Duration(milliseconds: lo + r.nextInt(hi - lo)));

    Future<void> weather(Wifi w) async {
      while (open()) {
        w.state = const ['mirë', 'mirë', 'ngadalë', 'ngadalë', 'me humbje', 'me humbje', 'i heshtur', 'pa internet', 'pa Wi-Fi'][r.nextInt(9)];
        did(w.state);
        await rest(1500, 6000);
      }
    }

    Future<void> work(Till t) async {
      final m = t.market, items = m.m.ss('products'), debtors = m.m.ss('customers');
      while (open()) {
        await rest(150, 900);
        final x = r.nextInt(40);
        if (x == 0) {
          // Fiket pa paralajmëruar dhe ndizet pas pak, ndoshta me portë tjetër.
          t.on = false;
          where.remove(t.lan.port);
          await t.lan.stop();
          did('fikje');
          await rest(500, 4000);
          await t.lan.start(t.business);
          where[t.lan.port] = t.wifi;
          t.on = true;
          continue;
        }
        if (x == 1) {
          t.join(m.wifis[r.nextInt(3)]);
          where[t.lan.port] = t.wifi;
          did('kalim te një Wi-Fi tjetër');
          continue;
        }
        final i = r.nextInt(items.length), p = items[i], q = 1 + r.nextInt(3), sum = (1.0 + i) * q, watch = Stopwatch()..start();
        m.sold[p] = (m.sold[p] ?? 0) + q;
        if (x < 6) {
          await t.offline.send('act', 'Dëmtim', '/stock/adjust', {'storeId': t.store, 'productId': p, 'type': 'waste', 'qty': -q, 'note': 'prova'}, businessId: t.business, userId: t.api.user, userName: t.name, queued: () => t.lan.own({'s': {t.store: {p: -q}}}));
          m.other++;
          continue;
        }
        final credit = x < 12 ? debtors[r.nextInt(debtors.length)] : null;
        if (credit != null) m.debt[credit] = (m.debt[credit] ?? 0) + sum;
        m.sales++;
        m.money += sum;
        await t.offline.sell({
          'id': const Uuid().v4(), 'registerId': t.register, 'shiftId': t.shift, 'soldBy': t.api.user, 'soldAt': DateTime.now().toUtc().toIso8601String(), 'customerId': credit,
          'items': [{'productId': p, 'qty': q, 'unitPrice': 1.0 + i, 'discount': 0}], 'payments': [{'method': credit == null ? 'cash' : 'credit', 'amount': sum}],
        }, businessId: t.business, userId: t.api.user, userName: t.name, total: sum, clearCart: () {}, restoreCart: () {});
        waits.add(watch.elapsedMilliseconds);
      }
    }

    final clock = Timer.periodic(const Duration(seconds: 3), (_) {
      for (final t in all) {
        unawaited(t.tick());
      }
    });
    await Future.wait([for (final m in markets) ...m.wifis.map(weather), for (final t in all) work(t)]);
    clock.cancel();
    final waiting = all.fold(0, (n, t) => n + t.offline.of(t.business).length);

    // Rrjeti përmirësohet: gjithçka duhet të arrijë, dhe çdo arkë të tregojë të njëjtat shifra.
    final heal = Stopwatch()..start();
    for (final m in markets) {
      for (final w in m.wifis) {
        w.state = 'mirë';
      }
    }
    while (all.any((t) => t.offline.of(t.business).isNotEmpty)) {
      if (heal.elapsed.inSeconds > 120) fail('Nuk u dërguan: ${[for (final t in all) for (final i in t.offline.of(t.business)) '${t.name} ${i.title} ${i.error}'].take(10)}');
      await Future.wait([for (final t in all) t.tick()]);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    final healed = heal.elapsedMilliseconds;
    var checks = 0;
    for (final (i, m) in markets.indexed) {
      final want = {for (final p in m.m.ss('products')) p: 5000 - (m.sold[p] ?? 0)}, owe = {for (final c in m.m.ss('customers')) c: m.debt[c] ?? 0};
      for (final t in m.tills) {
        await t.lan.stop();
        await t.fetch();
        final c = J.of(t.local.catalog(t.store));
        expect({for (final p in c.l('products')) p.s('id'): p.n('qty')}, want, reason: 'stoku, ${t.name}');
        expect({for (final x in c.l('customers')) x.s('id'): x.n('balance')}, owe, reason: 'borxhet, ${t.name}');
        checks += want.length + owe.length;
      }
      final total = J.of(J.of(await m.tills.first.api.call('/sales')).m['totals']);
      expect(total.i('count'), m.sales, reason: 'shitjet e marketit $i');
      expect(total.n('total'), m.money, reason: 'qarkullimi i marketit $i');
      checks += 2;
    }
    waits.sort();
    String s(num ms) => '${(ms / 1000).toStringAsFixed(1)} s';
    // ignore: avoid_print
    print('${markets.length} markete, ${all.length} arka, ${markets.length * 3} Wi-Fi, $secs s: ${markets.fold(0, (n, m) => n + m.sales)} shitje, ${markets.fold(0, (n, m) => n + m.other)} dëmtime\n'
        'rrjeti: $seen\n$waiting prisnin kur u ndal puna, u dërguan për ${s(healed)}\n'
        'pritja në arkë: gjysma nën ${s(waits[waits.length ~/ 2])}, 95% nën ${s(waits[waits.length * 95 ~/ 100])}, më e gjata ${s(waits.last)}\n$checks shifra të krahasuara, të gjitha të sakta');
  }, skip: server == null || file == null ? 'Vendosni SERVER dhe MARKETE' : false, timeout: const Timeout(Duration(minutes: 9)));
}

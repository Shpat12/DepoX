// Rrjeti lokal kur është keq: shumë pajisje bashkë, lidhje që humbin e vonohen, dhe rrjeti i ndarë në dy pjesë që shesin veçmas.
//   FARA=7 PAJISJE=15 flutter test test/lan_keq_test.dart
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/lan.dart';

import 'lan_test.dart' show Device, Server;

void main() {
  final many = int.parse(Platform.environment['PAJISJE'] ?? '12');
  for (final seed in Platform.environment['FARA'] == null ? [1] : [int.parse(Platform.environment['FARA']!)]) {
    test('$many pajisje, humbje, vonesa dhe ndarje, fara $seed', () async {
      HttpOverrides.global = null;
      final r = Random(seed), srv = Server()..stock = 100000;
      await srv.up();
      final all = [for (var i = 0; i < many; i++) await Device.make('P$i', srv, key: 'keq$seed-$many', on: false)], side = <int, int>{}; // porta → ana
      final open = <Socket>[];
      void hang() {
        for (final s in open) {
          s.destroy();
        }
        open.clear();
      }

      var bad = 0.0, split = false, refused = 0, lost = 0;
      // Rregullat vihen para lidhjes së parë: një lidhje e hapur më herët do të mbetej e gjallë edhe pasi rrjeti ndahet.
      for (final d in all) {
        d.lan.http.idleTimeout = Duration.zero; // çdo bisedë me lidhje të re, që humbja dhe ndarja të vlejnë
        d.lan.http.connectionFactory = (u, _, _) async {
          if (split && side[u.port] != side[d.lan.port]) {
            refused++;
            throw const SocketException('ndarë');
          }
          final x = r.nextDouble();
          if (x < bad) {
            lost++;
            if (x < bad / 2) throw const SocketException('humbi');
            // Lidhja prishet në mes të bisedës: tjetra ndoshta i mori ngjarjet, kjo nuk e di.
            final t = await Socket.startConnect(u.host, u.port);
            return ConnectionTask.fromSocket(t.socket.then((s) {
              // Ndarja i pret edhe këto: përndryshe një përgjigje e nisur kalon te ana tjetër.
              if (split && side[u.port] != side[d.lan.port]) s.destroy();
              open.add(s);
              Timer(Duration(milliseconds: 1 + r.nextInt(25)), s.destroy);
              return s;
            }), t.cancel);
          }
          if (bad > 0) await Future<void>.delayed(Duration(milliseconds: r.nextInt(200)));
          if (split && side[u.port] != side[d.lan.port]) throw const SocketException('ndarë gjatë pritjes');
          final t = await Socket.startConnect(u.host, u.port);
          return ConnectionTask.fromSocket(t.socket.then((s) {
            if (split && side[u.port] != side[d.lan.port]) s.destroy();
            open.add(s);
            return s;
          }), t.cancel);
        };
        await d.lan.start('b');
      }
      addTearDown(() async {
        for (final d in all) {
          await d.lan.stop();
        }
        await srv.down();
      });
      for (final d in all) {
        d.lan.manual = [for (final x in all) if (x != d) '127.0.0.1:${x.lan.port}'];
      }
      await srv.down();
      for (final d in all) {
        d.api.online.value = false;
      }
      var ops = 0;
      final sold = [0.0, 0.0];
      Future<void> work(int n) async {
        for (var i = 0; i < n; i++) {
          final d = all[r.nextInt(many)], q = 1.0 + r.nextInt(4);
          await d.sell(q);
          d.local.setCatalog('m', over('/pos/catalog?storeId=m', d.local.catalog('m'), [{'s': {'m': {'p': -q}}}])!);
          sold[side[d.lan.port] ?? 0] += q;
          ops++;
          if (i % 5 == 0) await Future<void>.delayed(Duration(milliseconds: r.nextInt(30)));
        }
      }

      final waits = <String>[];
      Future<void> same(String what, double Function(Device) want, {int s = 90}) async {
        final t = Stopwatch()..start();
        while (all.any((d) => (d.stock - want(d)).abs() > .001)) {
          if (t.elapsed.inSeconds > s) fail('$what:\n${[for (final d in all) if (d.stock != want(d)) '  ${d.name} (${side[d.lan.port]}): ${d.stock}, duhet ${want(d)}'].join('\n')}');
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        waits.add('$what ${(t.elapsedMilliseconds / 1000).toStringAsFixed(1)} s');
        // ignore: avoid_print
        print('  ${waits.last}');
      }

      double total(Device _) => 100000 - sold[0] - sold[1];
      await work(100);
      await same('rrjet i mirë', total);
      bad = .4;
      hang();
      await work(100);
      await same('40% e lidhjeve humbin', total);
      bad = 0;

      // Kablloja mes dy dhomave shkëputet: secila anë sheh vetëm punën e vet.
      for (final d in all) {
        side[d.lan.port] = all.indexOf(d).isEven ? 0 : 1;
      }
      final before = 100000 - sold[0];
      sold[0] = 0;
      split = true;
      hang(); // edhe bisedat e hapura priten
      await work(100);
      await same('rrjeti i ndarë', (d) => before - sold[side[d.lan.port]!]);
      split = false;
      await same('bashkimi', (_) => before - sold[0] - sold[1]);

      await srv.up();
      // Të gjitha e gjejnë serverin në të njëjtin çast.
      for (var i = 0; i < 40 && (i == 0 || all.any((d) => d.offline.of('b').isNotEmpty)); i++) {
        await Future.wait([for (final d in all) () async {
          d.api.online.value = true;
          await d.offline.sync('b');
        }()]);
      }
      await Future.wait([for (final d in all) d.fetch()]);
      await same('me server', (_) => srv.stock);
      expect((srv.stock, srv.done.length), (before - sold[0] - sold[1], ops));
      // ignore: avoid_print
      print('fara $seed, $many pajisje: $ops shitje, $lost lidhje të humbura, $refused të ndaluara nga ndarja; ${waits.join(', ')}');
    }, timeout: const Timeout(Duration(minutes: 8)));
  }
}

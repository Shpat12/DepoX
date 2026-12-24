import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/lan.dart';

import 'lan_test.dart' show Device, Server;

/// Një ditë e trazuar: pesë pajisje shesin, fiken e ndizen kur të duan (edhe me adresë tjetër), serveri bie dhe kthehet,
/// ndonjëherë vetëm për disa prej tyre. Një llogari e pavarur krahasohet me çdo pajisje dhe me serverin.
///   FARA=7 RAUNDE=60 flutter test test/lan_simulim_test.dart
void main() {
  final seeds = Platform.environment['FARA'] == null ? [1, 2, 3] : [int.parse(Platform.environment['FARA']!)], rounds = int.parse(Platform.environment['RAUNDE'] ?? '12');
  for (final seed in seeds) {
    test('rrjeti i trazuar, fara $seed', () async {
      HttpOverrides.global = null;
      final r = Random(seed), srv = Server()..stock = 100000;
      await srv.up();
      final all = [for (var i = 0; i < 5; i++) await Device.make('P$i', srv, key: 'fara$seed')], on = {...all}, count = <String, int>{};
      addTearDown(() async {
        for (final d in all) {
          await d.lan.stop();
        }
        await srv.down();
      });
      var truth = 100000.0, debt = 10.0, ops = 0, checks = 0;
      void did(String k) => count[k] = (count[k] ?? 0) + 1;
      void meet() {
        for (final d in on) {
          d.lan.manual = [for (final x in on) if (x != d) '127.0.0.1:${x.lan.port}'];
        }
      }

      // Kopja e vetë pajisjes: te aplikacioni e ndryshon faqja e arkës.
      void own(Device d, Map<String, dynamic> c) => d.local.setCatalog('m', over('/pos/catalog?storeId=m', d.local.catalog('m'), [c])!);
      Future<void> settle(String when) async {
        meet();
        final end = DateTime.now().add(const Duration(seconds: 25));
        while (on.any((d) => (d.stock - truth).abs() > .001 || (d.debt - debt).abs() > .001)) {
          if (DateTime.now().isAfter(end)) fail('$when, pas $ops veprimeve: duhet $truth / $debt, janë ${[for (final d in on) '${d.name}: ${d.stock} / ${d.debt}']}\n${[for (final d in all) '${d.name} ${d.lan.me.substring(0, 4)} porta ${d.lan.port} afër ${d.lan.near.length} ka ${{for (final r in d.local.db.select('select device, seq from lan_seen')) (r['device'] as String).substring(0, 4): r['seq']}} ngjarje ${d.local.db.select('select count(*) as n from lan_events').first['n']} adresa ${[for (final p in d.lan.peers.values) '${p.id.substring(0, 4)}@${p.address.isEmpty ? '-' : p.port}']} me dorë ${d.lan.manual}'].join('\n')}');
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }
        checks += on.length * 2;
      }

      meet();
      await srv.down();
      for (final d in all) {
        d.api.online.value = false;
      }
      for (var round = 0; round < rounds; round++) {
        for (var k = 0; k < 8; k++) {
          final d = on.elementAt(r.nextInt(on.length)), q = (r.nextInt(5) + 1).toDouble();
          switch (r.nextInt(6)) {
            case 0:
              final by = (r.nextInt(41) - 20).toDouble();
              await d.offline.send('act', 'Stoku', '/stock/adjust', {'productId': 'p', 'qty': by}, businessId: 'b', userId: 'u', userName: d.name, queued: () => d.offline.note('s', {'p': by}, 'm'));
              own(d, {'s': {'m': {'p': by}}});
              truth += by;
              did('korrigjime');
            case 1:
              await d.sell(q, credit: q);
              own(d, {'s': {'m': {'p': -q}}, 'd': {'c': q}});
              truth -= q;
              debt += q;
              did('shitje me borxh');
            default:
              await d.sell(q);
              own(d, {'s': {'m': {'p': -q}}});
              truth -= q;
              did('shitje');
          }
          ops++;
          // Dikush fiket në mes të punës, pa paralajmëruar; dikush ndizet dhe merr portën e lirë.
          if (r.nextInt(5) == 0 && on.length > 2) {
            final x = on.elementAt(r.nextInt(on.length));
            on.remove(x);
            await x.lan.stop();
            did('fikje');
          } else if (r.nextInt(4) == 0 && on.length < all.length) {
            final x = all.firstWhere((d) => !on.contains(d));
            await x.lan.start('b');
            on.add(x);
            meet();
            did('ndezje');
          }
        }
        // Ndizen të gjitha: secila duhet të tregojë të njëjtin stok dhe borxh, edhe punën e bërë kur ishte e fikur.
        for (final x in all.where((d) => !on.contains(d)).toList()) {
          await x.lan.start('b');
          on.add(x);
        }
        await settle('raundi $round');
        if (r.nextInt(3) == 0) {
          // Serveri kthehet vetëm për disa; ato marrin kopje të re, ndërsa të tjerat ende kanë punë pa dërguar.
          await srv.up();
          final some = [for (final d in all) if (r.nextBool()) d];
          // Të gjitha njëkohësisht: njëra merr kopjen ndërsa tjetra ende dërgon.
          await Future.wait([
            for (final d in some) () async {
              d.api.online.value = true;
              await d.offline.sync('b');
              if (d.offline.of('b').isNotEmpty) fail('radha e ${d.name}: ${d.offline.of('b').first.error}');
              await d.fetch();
            }(),
          ]);
          // Arka e rifreskon kopjen çdo minutë; këtu mjafton një herë.
          for (final d in some) {
            await d.fetch();
          }
          did('kthime të serverit');
          await settle('serveri për ${some.length} pajisje');
          await srv.down();
          for (final d in all) {
            d.api.online.value = false;
          }
        }
      }
      await srv.up();
      for (final d in all) {
        d.api.online.value = true;
        await d.offline.sync('b');
      }
      for (final d in all) {
        await d.fetch();
        expect((d.stock, d.debt, d.offline.of('b').length), (truth, debt, 0), reason: 'fundi, ${d.name}');
      }
      expect((srv.stock, srv.done.length), (truth, ops), reason: 'serveri: çdo veprim saktësisht një herë');
      // ignore: avoid_print
      print('fara $seed: $ops veprime $count, $checks shifra të krahasuara, stoku $truth');
    }, timeout: const Timeout(Duration(minutes: 10)));
  }
}

import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/lan.dart';

import 'lan_test.dart' show Device, Server;

/// Një ditë e trazuar: pesë pajisje shesin, fiken e ndizen kur të duan (edhe me adresë tjetër), serveri bie dhe kthehet,
/// ndonjëherë vetëm për disa prej tyre. Një llogari e pavarur krahasohet me çdo pajisje dhe me serverin.
///   FARA=7 RAUNDE=60 flutter test test/lan_simulim_test.dart
void main() {
  final seeds = Platform.environment['FARA'] == null ? [1, 2, 3, 4, 5] : [int.parse(Platform.environment['FARA']!)], rounds = int.parse(Platform.environment['RAUNDE'] ?? '8');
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
      var truth = 100000.0, debt = 10.0, ops = 0, checks = 0, price = 1.0, n = 0;
      final fresh = <String, double>{};
      String? shift; // turni i arkës 1
      String wrong(Device d) => [
            if ((d.stock - truth).abs() > .001) 'stoku ${d.stock}, duhet $truth',
            if ((d.debt - debt).abs() > .001) 'borxhi ${d.debt}, duhet $debt',
            if (d.price != price) 'çmimi ${d.price}, duhet $price',
            if ('${(d.fresh.entries.map((e) => '${e.key}=${e.value}').toList()..sort())}' != '${(fresh.entries.map((e) => '${e.key}=${e.value}').toList()..sort())}') 'produktet e reja ${d.fresh}, duhet $fresh',
            if ((d.shift('r1') == null) != (shift == null)) 'arka 1 ${d.shift('r1')}, duhet $shift',
          ].join('; ');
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
        while (on.any((d) => wrong(d).isNotEmpty)) {
          if (DateTime.now().isAfter(end)) fail('$when, pas $ops veprimeve:\n${[for (final d in on) if (wrong(d).isNotEmpty) '  ${d.name}: ${wrong(d)}'].join('\n')}');
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }
        checks += on.length * 5;
      }

      meet();
      await srv.down();
      for (final d in all) {
        d.api.online.value = false;
      }
      for (var round = 0; round < rounds; round++) {
        // Të gjitha e shohin njësoj: hapet ose mbyllet arka 1 (një arkë, një arkëtar), dhe ndonjëherë numërohet malli.
        if (r.nextBool()) {
          final d = all[r.nextInt(5)];
          final open = d.shift('r1') as String?;
          if (open == null) {
            final id = 'turni-${n++}', at = DateTime.now().toUtc().toIso8601String();
            d.offline.addShift(businessId: 'b', userId: 'u', userName: d.name, payload: {'id': id, 'registerId': 'r1', 'openingFloat': 0, 'openedAt': at});
            own(d, {'t': {'id': 'r1', 'shift': id, 'at': at, 'by': d.name}});
            shift = id;
          } else {
            await d.offline.send('close', 'Mbyllje', '/shifts/$open/close', {'countedCash': 1}, businessId: 'b', userId: 'u', userName: d.name);
            own(d, {'t': {'id': 'r1', 'shift': null}});
            shift = null;
          }
          did('hapje e mbyllje arke');
          ops++;
        }
        if (r.nextInt(3) == 0) {
          final d = all[r.nextInt(5)], n = truth + r.nextInt(9) - 4;
          await Future<void>.delayed(const Duration(milliseconds: 5));
          await d.offline.send('act', 'Inventar', '/stock/inventory', {'items': [{'productId': 'p', 'counted': n}]}, businessId: 'b', userId: 'u', userName: d.name, queued: () => d.offline.note('c', {'p': n}, 'm'));
          own(d, {'c': {'m': {'p': n}}});
          truth = n;
          ops++;
          did('inventarë');
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        for (var k = 0; k < 8; k++) {
          final d = on.elementAt(r.nextInt(on.length)), q = (r.nextInt(5) + 1).toDouble();
          switch (r.nextInt(12)) {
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
            case 2:
              // Çmimi: vlen ai që u vendos i fundit.
              final p = (r.nextInt(900) + 100) / 100;
              await Future<void>.delayed(const Duration(milliseconds: 3));
              await d.offline.send('act', 'Çmimi', '/products/p/price', {'salePrice': p}, businessId: 'b', userId: 'u', userName: d.name, queued: () => d.lan.own({'p': {'p': p}}));
              price = p;
              did('çmime');
            case 3:
              final id = 'i-ri-${n++}', first = r.nextInt(50).toDouble();
              await d.offline.send('new', 'Produkt i ri', '/products', {'id': id, 'initialStock': first}, key: id, businessId: 'b', userId: 'u', userName: d.name, queued: () => d.lan.own({'n': {'id': id, 'name': id, 'salePrice': 2.0, 'barcodes': <String>[]}, 's': {'m': {id: first}}}));
              fresh[id] = first;
              did('produkte të reja');
            case 4 when d.fresh.isNotEmpty:
              // Shitet edhe produkti që e krijoi një pajisje tjetër dhe që serveri ende nuk e njeh.
              final id = d.fresh.keys.elementAt(r.nextInt(d.fresh.length));
              await d.sell(q, product: id);
              own(d, {'s': {'m': {id: -q}}});
              fresh[id] = fresh[id]! - q;
              did('shitje të produktit të ri');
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
              if (d.offline.of('b').where((i) => i.error != null).firstOrNull case final i?) fail('${d.name}, ${i.title}: ${i.error}');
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
      }
      // Kush pret punën e një tjetre e dërgon herën tjetër, si çdo 15 sekonda te aplikacioni.
      for (var i = 0; i < 40 && all.any((d) => d.offline.of('b').isNotEmpty); i++) {
        for (final d in all) {
          await d.offline.sync('b');
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(srv.lost, isEmpty);
      for (final d in all) {
        await d.fetch();
        expect(wrong(d), '', reason: 'fundi, ${d.name}');
        expect((d.stock, d.debt, d.offline.of('b').length), (truth, debt, 0), reason: 'fundi, ${d.name}');
      }
      expect((srv.stock, srv.done.length), (truth, ops), reason: 'serveri: çdo veprim saktësisht një herë');
      // ignore: avoid_print
      print('fara $seed: $ops veprime $count, $checks shifra të krahasuara, stoku $truth');
    }, timeout: const Timeout(Duration(minutes: 10)));
  }
}

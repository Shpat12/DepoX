// Situatat e rralla: printeri, ora, disku, serveri i prishur, Wi-Fi me hyrje, programi i hapur dy herë.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/api.dart';
import 'package:marketetos/core/local.dart';
import 'package:marketetos/core/offline.dart';
import 'package:marketetos/core/print.dart';
import 'package:marketetos/main.dart' show onlyOne;
import 'package:sqlite3/sqlite3.dart';

/// Printer i rremë: [status] janë dy bajtët e gjendjes; null = nuk e njeh pyetjen.
class FakePrinter {
  FakePrinter({this.status = const [0x12, 0x12], this.read = true, this.cut = false});
  List<int>? status;
  bool read, cut;
  final got = <int>[];
  int asked = 0;
  late ServerSocket s;
  Future<String> open() async {
    s = await ServerSocket.bind('127.0.0.1', 0);
    s.listen((c) {
      if (cut) return c.destroy();
      if (!read) return;
      c.listen((b) {
        got.addAll(b);
        if (b.length >= 6 && b[0] == 0x10 && b[1] == 0x04) {
          asked++;
          if (status != null) c.add(status!);
        }
      }, onError: (_) {}, onDone: c.destroy);
    });
    return '127.0.0.1:${s.port}';
  }
}

void main() {
  late Local local;
  setUp(() async => local = await Local.open(':memory:'));
  Future<String> print(PrintService p) async {
    try {
      await p.lines([const PLine.center('Prova')], 'x');
      return 'ok';
    } catch (e) {
      return '$e';
    }
  }

  Future<(PrintService, FakePrinter)> with_(FakePrinter f) async {
    local
      ..set('printMode', 'net')
      ..set('printerIp', await f.open());
    addTearDown(f.s.close);
    return (PrintService(local), f);
  }

  group('printeri në rrjet', () {
    test('i rregullt: pyetet, pastaj printon', () async {
      final (p, f) = await with_(FakePrinter());
      expect(await print(p), 'ok');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(String.fromCharCodes(f.got), contains('Prova'));
    });
    test('pa letër, kapaku i hapur, gabim: thuhet, dhe asgjë nuk dërgohet', () async {
      for (final (s, why) in [(const [0x12, 0x72], 'letra'), (const [0x32, 0x12], 'letra'), (const [0x16, 0x12], 'Kapaku'), (const [0x52, 0x12], 'gabim')]) {
        final (p, f) = await with_(FakePrinter(status: s));
        expect(await print(p), contains(why), reason: '$s');
        expect(String.fromCharCodes(f.got), isNot(contains('Prova')));
      }
    });
    test('pasi vendoset letra printon', () async {
      final (p, f) = await with_(FakePrinter(status: const [0x12, 0x72]));
      expect(await print(p), contains('letra'));
      f.status = const [0x12, 0x12];
      expect(await print(p), 'ok');
    });
    test('letra afër fundit nuk e ndal', () async => expect(await print((await with_(FakePrinter(status: const [0x12, 0x1E]))).$1), 'ok'));
    test('nuk e njeh pyetjen: printon, dhe herën tjetër nuk pritet', () async {
      final (p, f) = await with_(FakePrinter(status: null));
      expect(await print(p), 'ok');
      final w = Stopwatch()..start();
      expect(await print(p), 'ok');
      expect(w.elapsedMilliseconds, lessThan(700));
      expect(f.asked, 1);
    });
    test('përgjigje pa kuptim: printon', () async => expect(await print((await with_(FakePrinter(status: const [0xFF, 0x00]))).$1), 'ok'));
    test('i fikur, i këputur, pa adresë', () async {
      final (p, f) = await with_(FakePrinter(cut: true));
      expect(await print(p), anyOf('ok', contains('Printeri nuk u përgjigj')));
      await f.s.close();
      expect(await print(p), contains('Printeri nuk u përgjigj'));
      local.set('printerIp', '');
      expect(await print(p), contains('Vendosni adresën'));
    });
    test('pranon lidhjen por ka ngrirë: nuk pritet pa fund', () async {
      final (p, _) = await with_(FakePrinter(read: false));
      final w = Stopwatch()..start();
      await print(p);
      expect(w.elapsed.inSeconds, lessThan(14));
    });
  });

  group('ora', () {
    test('ora e kthyer në vitin 2000 nuk e merr shitjen me vete', () {
      final now = DateTime.now();
      local.set('clock', now.add(const Duration(days: 900)).toUtc().toIso8601String()); // për pajisjen, koha e njohur është shumë përpara
      final api = Api(local);
      expect(api.clockBroken, isTrue);
      expect(api.now.difference(now).inDays, 900);
      api.markClock(); // ora e prishur nuk shënohet
      expect(local.get('clock'), startsWith('${now.add(const Duration(days: 900)).toUtc().year}'));
    });
    test('ora e rregullt, ndryshimi i orës verore dhe dallimi i vogël nuk njoftojnë', () {
      for (final by in [Duration.zero, const Duration(minutes: 50), const Duration(days: -40)]) {
        local.set('clock', DateTime.now().add(by).toUtc().toIso8601String());
        expect(Api(local).clockBroken, isFalse, reason: '$by');
      }
    });
    test('dallimi i njohur nga serveri vlen edhe pa internet', () {
      local
        ..set('skew', '${-const Duration(days: 730).inMilliseconds}') // ora e pajisjes dy vjet prapa
        ..set('clock', DateTime.now().add(const Duration(days: 730)).toUtc().toIso8601String());
      final api = Api(local);
      expect(api.clockBroken, isFalse);
      expect(api.now.difference(DateTime.now()).inDays, inInclusiveRange(729, 730));
    });
    test('ora u ndreq me dorë: dallimi i vjetër harrohet', () {
      local
        ..set('skew', '${-const Duration(days: 9000).inMilliseconds}')
        ..set('clock', DateTime.now().subtract(const Duration(hours: 2)).toUtc().toIso8601String());
      expect(Api(local).now.difference(DateTime.now()).inMinutes.abs(), lessThan(1));
    });
  });

  group('serveri i prishur', () {
    late HttpServer s;
    var status = 200, reply = '{"number":7}';
    final got = <String>[];
    final only = <String>{};
    setUp(() async {
      got.clear();
      only.clear();
      s = await HttpServer.bind('127.0.0.1', 0);
      s.listen((q) async {
        final body = await utf8.decodeStream(q), id = body.isEmpty ? '' : '${(jsonDecode(body) as Map)['id']}';
        if (q.method == 'POST') got.add(id);
        final bad = only.isNotEmpty && only.contains(id);
        q.response
          ..statusCode = bad ? 500 : status
          ..write(bad ? '{"code":"server_error","message":"x"}' : reply);
        await q.response.close();
      });
    });
    tearDown(() => s.close(force: true));
    Future<int?> sell(Offline o, String id, {void Function()? back}) => o.sell({'id': id, 'soldAt': DateTime.now().toUtc().toIso8601String(), 'items': const [], 'payments': const []},
        businessId: 'b', userId: 'u', userName: 'A', total: 1, clearCart: () {}, restoreCart: back ?? () => fail('shporta u kthye'));
    Offline fresh() {
      final api = Api(local)..base = 'http://127.0.0.1:${s.port}';
      return Offline(local, api);
    }

    test('databaza e ndalur (503), gabimi i serverit (500), faqja e Wi-Fi-së: shitja mbetet në pajisje dhe dërgohet vetë', () async {
      for (final (c, r) in [(503, '{"code":"busy","message":"x"}'), (500, '{"code":"server_error","message":"x"}'), (200, '<html>Hyni në Wi-Fi</html>'), (511, 'login'), (302, 'x'), (502, '')]) {
        (status, reply) = (c, r);
        final o = fresh(), id = 'id-$c-${r.length}';
        expect(await sell(o, id), isNull, reason: '$c');
        expect(o.of('b').map((i) => i.id), contains(id));
        (status, reply) = (200, '{"number":7}');
        o.api.online.value = true;
        await o.sync('b');
        expect(o.of('b'), isEmpty, reason: '$c');
        expect(got.where((g) => g == id).length, 2);
      }
    });
    test('refuzimi i vërtetë e kthen shportën', () async {
      (status, reply) = (409, '{"code":"closed","message":"Arka është e mbyllur"}');
      var back = false;
      await expectLater(sell(fresh(), 'r', back: () => back = true), throwsA(isA<ApiError>()));
      expect(back, isTrue);
      (status, reply) = (200, '{"number":7}');
    });
    test('një shitje që e rrëzon serverin nuk i mban peng të tjerat', () async {
      final o = fresh();
      o.api.online.value = false;
      for (final id in ['a', 'keqe', 'b', 'c']) {
        await sell(o, id);
      }
      only.add('keqe');
      o.api.online.value = true;
      await o.sync('b');
      expect(o.of('b').map((i) => i.id), ['keqe']);
      only.clear();
      await o.sync('b');
      expect(o.of('b'), isEmpty);
    });
  });

  test('disku plot: gabimi del i qartë, dhe asgjë nuk mbetet përgjysmë', () async {
    final dir = await Directory.systemTemp.createTemp('disku');
    addTearDown(() => dir.delete(recursive: true));
    final l = await Local.open('${dir.path}/x.db');
    l.set('para', 'po');
    l.db.execute('pragma max_page_count = ${l.db.select('pragma page_count').first.values.first}');
    Object? e;
    try {
      l.tx(() {
        l.set('para', 'jo');
        for (var i = 0; i < 400; i++) {
          l.set('k$i', 'x' * 4000);
        }
      });
    } catch (x) {
      e = x;
    }
    expect(e, isA<SqliteException>().having((x) => x.resultCode, 'kodi', 13));
    expect(l.get('para'), 'po');
    expect(l.get('k0'), isNull);
    // Pasi lirohet vend, puna vazhdon pa e rihapur programin.
    l.db.execute('pragma max_page_count = 1000000');
    l.tx(() => l.set('pas', 'po'));
    expect(l.get('pas'), 'po');
    l.db.close();
  });

  test('programi hapet një herë; kyçi lirohet kur i pari mbyllet me forcë', () async {
    final dir = await Directory.systemTemp.createTemp('kyci');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/k', other = await Process.start('python3', ['-c', 'import fcntl,sys,time\nf=open(sys.argv[1],"a")\nfcntl.lockf(f,fcntl.LOCK_EX)\nprint("gati",flush=True)\ntime.sleep(60)', path]);
    // Dëgjimi nuk ndërpritet: me lidhjen e mbyllur ndihmësi përfundon vetë dhe e liron kyçin.
    final ready = Completer<void>();
    other.stdout.transform(utf8.decoder).listen((x) => x.contains('gati') && !ready.isCompleted ? ready.complete() : null);
    await ready.future;
    expect(await onlyOne(path), isFalse);
    other.kill(ProcessSignal.sigkill);
    await other.exitCode;
    expect(await onlyOne(path), isTrue);
  }, skip: Platform.isWindows);
}

// Përditësimi: cili version zgjidhet, çka e ndalon, dhe që një skedar i gabuar nuk nis kurrë.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/api.dart';
import 'package:marketetos/core/local.dart';
import 'package:marketetos/core/update.dart';

import 'releases.dart';

void main() {
  final dir = Directory.systemTemp.createTempSync('perditesimi');
  TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
  HttpOverrides.global = null;
  late Releases web;
  late Local local;
  late Updater u;
  late List<File> ran;
  var version = '1.4.0';
  setUp(() async {
    web = Releases();
    await web.up();
    local = await Local.open(':memory:');
    ran = [];
    version = '1.4.0';
    u = Updater(local, Api(local))
      ..site = web.site
      ..files = web.files
      ..platform = 'windows'
      ..current = (() async => version)
      ..launch = (f) async => ran.add(f);
    await u.clean();
  });
  tearDown(() => web.s.close(force: true));
  tearDownAll(() => dir.deleteSync(recursive: true));
  Matcher says(String t) => throwsA(isA<Fail>().having((e) => e.message, 'teksti', contains(t)));

  test('versionet krahasohen si numra', () {
    expect(compareVersions('1.10.0', '1.9.9'), greaterThan(0));
    expect(compareVersions('1.4.0+5', '1.4.0'), 0);
    expect(compareVersions('1.4.0', '2.0.0'), lessThan(0));
  });

  test('zgjidhet më i riu i kësaj platforme, dhe vetëm një skedar i besueshëm', () async {
    web
      ..add('1.3.0')
      ..add('1.4.0')
      ..add('9.0.0', platform: 'android')
      ..add('8.0.0', draft: true)
      ..add('7.0.0', url: 'https://tjeter.example/MarketetOS-7.0.0-windows.exe')
      ..add('6.0.0', digest: '')
      ..add('5.0.0', name: '../../MarketetOS.exe')
      ..add('1.9.0')
      ..add('1.10.0');
    expect((await u.check())!.version, '1.10.0');
    expect(u.quiet, isFalse);
    u.later();
    expect(u.quiet, isTrue);
    version = '1.10.0';
    expect(await u.check(), isNull);
    u.platform = 'android';
    expect((await u.check())!.version, '9.0.0');
    expect(u.quiet, isFalse);
    u.platform = null; // Linux, iPhone
    expect(await u.check(), isNull);
  });

  test('kontrolli i përditshëm: një herë, në heshtje, dhe mund të fiket', () async {
    web
      ..add('1.5.0')
      ..down = true;
    await u.daily();
    expect(u.newest, isNull);
    await expectLater(u.check(), says('Nuk u arrit faqja'));
    web.down = false;
    await u.daily(); // brenda orës nuk provohet përsëri
    expect(u.newest, isNull);
    await u.check();
    expect(u.newest!.version, '1.5.0');
    final other = Updater(local, u.api)
      ..site = web.site
      ..files = web.files
      ..platform = 'windows'
      ..current = u.current
      ..auto = false;
    local.set('updateSeen', null);
    await other.daily();
    expect(other.newest, isNull);
    other.auto = true;
    await other.daily();
    expect(other.newest, isNotNull);
  });

  test('shkarkohet, kontrollohet dhe niset; herën e dytë nuk shkarkohet përsëri', () async {
    web.add('1.5.0');
    final r = (await u.check())!, seen = <double>[];
    await u.install(r, progress: seen.add);
    expect(ran.single.readAsBytesSync(), web.body);
    expect(ran.single.path, endsWith('MarketetOS-1.5.0-windows.exe'));
    expect(seen.last, 1);
    await u.install(r);
    expect((web.served, ran.length), (1, 2));
    ran.first.writeAsBytesSync([1, 2, 3]); // dikush e ndryshoi në disk
    await u.install(r);
    expect((web.served, ran.last.lengthSync()), (2, web.body.length));
    await u.clean();
    expect(ran.last.existsSync(), isFalse);
  });

  test('skedari i gabuar, i prerë ose i ndërprerë nuk niset', () async {
    web.add('1.5.0');
    final r = (await u.check())!;
    web.corrupt = true;
    await expectLater(u.install(r), says('nuk është ai që u publikua'));
    web
      ..corrupt = false
      ..cut = 300000;
    await expectLater(u.install(r), says('Shkarkimi u ndërpre'));
    web
      ..cut = null
      ..slow = true;
    var stop = false;
    await expectLater(u.install(r, stop: () => stop, progress: (p) => stop = p > .2), says('Shkarkimi u ndërpre.'));
    expect(ran, isEmpty);
    web.slow = false;
    await u.install(r);
    expect(ran, hasLength(1));
  });

  test('nuk fillon me arkë të hapur, me punë pa dërguar, as pa serverin e duhur', () async {
    web.add('1.5.0');
    var r = (await u.check())!;
    Map<String, Object?> cat(String? shift) => {'products': <Object>[], 'registers': [{'id': 'r1', 'name': 'Arka 1', 'shiftId': shift}, {'id': 'r2', 'name': 'Arka 2', 'shiftId': 's2'}]};
    local
      ..set('register:m', 'r1')
      ..setCatalog('m', cat('s1'));
    await expectLater(u.install(r), says('«Arka 1» është e hapur'));
    // Arka e hapur te një pajisje tjetër nuk pengon.
    local.setCatalog('m', cat(null));
    expect(u.blocker(), isNull);
    // Një shitje e bërë gjatë shkarkimit.
    web.slow = true;
    await expectLater(u.install(r, progress: (p) {
      if (p > .5) local.setCatalog('m', cat('s1'));
    }), says('është e hapur'));
    local.setCatalog('m', cat(null));
    web.slow = false;

    final srv = await HttpServer.bind('127.0.0.1', 0);
    var level = kLevel;
    srv.listen((q) => q.response
      ..write(jsonEncode({'app': 'marketetos', 'level': level}))
      ..close());
    web
      ..list.clear()
      ..add('1.6.0', level: kLevel + 1);
    r = (await u.check())!;
    await expectLater(u.install(r), says('Serveri nuk u arrit'));
    u.api.base = 'http://127.0.0.1:${srv.port}';
    await expectLater(u.install(r), says('Përditësoni fillimisht serverin'));
    level = kLevel + 1;
    await u.install(r);
    expect(ran, hasLength(1));
    await srv.close(force: true);
  });
}

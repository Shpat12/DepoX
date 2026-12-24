// Kush e lexon foton kur pajisja nuk mundet: një tjetër në rrjet, pastaj serveri, dhe çka thuhet kur s'ka askënd.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:marketetos/core/api.dart';
import 'package:marketetos/core/invoice.dart' show Word;
import 'package:marketetos/core/lan.dart';
import 'package:marketetos/core/local.dart';
import 'package:marketetos/core/ocr.dart';
import 'package:marketetos/core/offline.dart';
import 'package:marketetos/core/read.dart';

OcrPage page(String by) => (words: [Word(by, 1, 2, 3.5, 4, 5, sure: .9)], sure: .9, width: 10, height: 20, picture: Uint8List.fromList([1, 2, 3]));

class Device {
  Device(this.local) : api = Api(local) {
    lan = Lan(local, api, Offline(local, api));
    reader = PhotoReader(local, api, lan)..memory = () => free;
  }
  final Local local;
  final Api api;
  late final Lan lan;
  late final PhotoReader reader;
  int? free = 4000;
  int reads = 0;
  static Future<Device> make(String name, int server) async {
    final l = await Local.open(':memory:')..set('server', 'http://127.0.0.1:$server')..setJson('lanKey:b', {'key': base64Encode(List.filled(32, 7))});
    final d = Device(l)..lan.user = name;
    d.reader.read = (p) async {
      d.reads++;
      return page(name);
    };
    await d.lan.start('b');
    return d;
  }
}

Future<void> until(bool Function() f) async {
  for (var i = 0; i < 300 && !f(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  expect(f(), isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  final photo = img.encodeJpg(img.Image(width: 300, height: 200));

  test('radha: vetë, pajisja tjetër, serveri, askush', () async {
    var code = 200, asked = 0;
    final srv = await HttpServer.bind('127.0.0.1', 0);
    srv.listen((q) async {
      final b = await q.fold<int>(0, (n, x) => n + x.length);
      if (q.uri.path == '/api/supply/read') {
        asked++;
        expect(b, greaterThan(500));
        q.response.statusCode = code;
        q.response.write(jsonEncode(code == 200 ? packPage(page('serveri')) : {'code': 'busy', 'message': 'Serveri po lexon fatura të tjera.'}));
      }
      await q.response.close();
    });
    final a = await Device.make('A', srv.port), b = await Device.make('B', srv.port), said = <String>[];
    b.lan.manual = ['127.0.0.1:${a.lan.port}'];
    await until(() => a.lan.near.length == 1 && b.lan.near.length == 1);
    Future<String> go() async {
      said.clear();
      final r = await a.reader(photo, said.add);
      expect(r.page.words.single.x1, 3.5);
      expect(r.page.picture, [1, 2, 3]);
      return '${r.page.words.single.text}|${said.length}';
    }

    // Kur mundet, lexon vetë dhe nuk dërgon asgjë.
    expect(await go(), 'A|0');
    expect((a.reads, b.reads, asked), (1, 0, 0));

    // Pak memorie: nuk provohet fare këtu, lexon pajisja tjetër.
    a.free = 200;
    expect(await go(), 'B|1');
    expect(said.single, contains('B'));
    expect((a.reads, b.reads, asked), (1, 1, 0));

    // As tjetra nuk ka memorie, ose modeli i saj dështon: serveri.
    b.free = 200;
    expect(await go(), 'serveri|2');
    b.free = 4000;
    b.reader.read = (_) => throw StateError('model');
    expect(await go(), 'serveri|2');

    // Tjetra është e zënë me një lexim: serveri, pa pritur.
    final wait = Completer<OcrPage>();
    b.reader.read = (_) => wait.future;
    final first = a.lan.askRead(a.lan.helpers.single, photo);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(await go(), 'serveri|2');
    wait.complete(page('B'));
    expect(await first, isNotNull);

    // Tjetra fiket ndërsa duket ende në rrjet: serveri.
    await b.lan.stop();
    expect(await go(), 'serveri|2');

    // Askush: serveri i zënë e thotë arsyen; pa server thuhet se s'u gjet askush.
    code = 429;
    await expectLater(go(), throwsA(isA<Fail>().having((e) => e.message, 'teksti', allOf(contains('nuk ka memorie'), contains('po lexon fatura të tjera')))));
    await srv.close(force: true);
    await expectLater(go(), throwsA(isA<Fail>().having((e) => e.message, 'teksti', contains('Nuk u gjet'))));

    // Një skedar që nuk është foto nuk i dërgohet askujt.
    await expectLater(a.reader(Uint8List.fromList(utf8.encode('jo foto')), said.add), throwsFormatException);
    expect(a.reads, 1);
    await a.lan.stop();
  });

  test('problemet gjatë leximit në vetë pajisjen', () async {
    var asked = 0;
    final srv = await HttpServer.bind('127.0.0.1', 0);
    srv.listen((q) async {
      await q.drain<void>();
      if (q.uri.path == '/api/supply/read') asked++;
      q.response.write(jsonEncode(packPage(page('serveri'))));
      await q.response.close();
    });
    final a = await Device.make('A', srv.port);
    Future<String> go() async => (await a.reader(photo, (_) {})).page.words.single.text;

    // Modeli dështon.
    a.reader.read = (_) => throw StateError('nuk u ngarkua');
    expect(await go(), 'serveri');
    expect(a.reader.weak, isFalse);

    // Zgjat shumë: serveri përgjigjet para tij.
    final slow = Completer<OcrPage>();
    a.reader
      ..patience = const Duration(milliseconds: 200)
      ..read = (_) => slow.future;
    expect(await go(), 'serveri');
    slow.complete(page('A'));
    await Future<void>.delayed(Duration.zero);

    // Aplikacioni u mbyll gjatë leximit: herën tjetër pajisja nuk rrezikon më e para.
    a.reader.read = (_) async => page('A');
    expect(await go(), 'A');
    a.local.setFlag('ocrRunning', true);
    asked = 0;
    expect(await go(), 'serveri');
    expect(await go(), 'serveri');
    expect(asked, 2);
    // Pa server dhe pa tjetër, por me memorie: provon vetë.
    await srv.close(force: true);
    a.api.online.value = false;
    expect(await go(), 'A');
    a.reader.forget();
    expect(a.reader.weak, isFalse);
    await a.lan.stop();
  });

  test('fotoja zvogëlohet dhe drejtohet para dërgimit', () async {
    final big = img.Image(width: 4000, height: 3000)..exif.imageIfd.orientation = 6;
    img.fillRect(big, x1: 0, y1: 0, x2: 1999, y2: 2999, color: img.ColorRgb8(255, 0, 0));
    final out = img.decodeJpg(await lighter(img.encodeJpg(big)))!;
    expect((out.width, out.height), (1725, 2300));
    // Gjysma e majtë e kuqe, e kthyer 90° djathtas, bie sipër.
    expect(out.getPixel(800, 300).r, greaterThan(200));
    expect(out.getPixel(800, 2000).r, lessThan(60));
  });

  test('memoria e lirë lexohet', () => expect(freeMemory(), greaterThan(100)), skip: !Platform.isLinux && !Platform.isWindows);
}

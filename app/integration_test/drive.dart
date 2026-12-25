// Mjetet e përbashkëta të provave: kablloja e rrjetit dhe prekja e ekranit si një njeri.
import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/main.dart' as app;
import 'package:marketetos/shell.dart' as shell;
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:path_provider/path_provider.dart';

const server = String.fromEnvironment('SERVER', defaultValue: 'localhost:8080'), shots = String.fromEnvironment('SHOTS');

/// Kablloja e rrjetit: një ndërmjetës që mund të shkëputet gjatë provës.
class Wire {
  late ServerSocket _s;
  int port = 0;
  final _open = <Socket>[];
  Future<void> plug() async {
    _s = await ServerSocket.bind('127.0.0.1', port);
    port = _s.port;
    final to = server.split(':');
    _s.listen((a) async {
      _open.add(a);
      try {
        final b = await Socket.connect(to[0], int.parse(to[1]));
        _open.add(b);
        a.listen(b.add, onDone: b.destroy, onError: (_) => b.destroy());
        b.listen(a.add, onDone: a.destroy, onError: (_) => a.destroy());
      } catch (_) {
        a.destroy();
      }
    }, onError: (_) {});
  }

  Future<void> cut() async {
    await _s.close();
    for (final s in _open) {
      s.destroy();
    }
    _open.clear();
  }
}

String phoneCode(String secret) {
  const abc = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  final bits = secret.replaceAll('=', '').split('').map((c) => abc.indexOf(c).toRadixString(2).padLeft(5, '0')).join();
  final key = [for (var i = 0; i + 8 <= bits.length; i += 8) int.parse(bits.substring(i, i + 8), radix: 2)];
  final h = Hmac(sha1, key).convert((ByteData(8)..setUint64(0, DateTime.now().millisecondsSinceEpoch ~/ 30000)).buffer.asUint8List()).bytes, o = h.last & 15;
  return '${(((h[o] & 127) << 24) | (h[o + 1] << 16) | (h[o + 2] << 8) | h[o + 3]) % 1000000}'.padLeft(6, '0');
}

/// Kamera e rreme që «sheh» kodet që i japim; ndez edhe pjesët që shfaqen vetëm në telefon.
class FakeCamera extends MobileScannerPlatform {
  FakeCamera.on() {
    isPhoneOs = true;
    MobileScannerPlatform.instance = this;
  }
  final _codes = StreamController<BarcodeCapture?>.broadcast();
  void see(String code) => _codes.add(BarcodeCapture(barcodes: [Barcode(rawValue: code)]));
  @override
  Stream<BarcodeCapture?> get barcodesStream => _codes.stream;
  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();
  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();
  @override
  Widget buildCameraView() => const ColoredBox(color: Colors.black);
  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async => const MobileScannerViewAttributes(cameraDirection: CameraFacing.back, currentTorchMode: TorchState.unavailable, size: Size(640, 480));
  @override
  Future<void> stop() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> updateScanWindow(Rect? window) async {}
  @override
  Future<void> dispose() async {}
}

class Drive {
  Drive(this.t);
  final WidgetTester t;

  Future<void> tick([int ms = 60]) => t.pump(Duration(milliseconds: ms));
  void step(String s) {
    expect(t.takeException(), isNull, reason: s);
    debugPrint('✓ $s');
  }

  Future<void> shot(String n) async {
    if (shots.isEmpty) return;
    await tick(400);
    await Process.run('import', ['-window', 'root', '$shots/$n.png']);
  }

  Future<void> wait(Finder f, {int s = 10, bool gone = false}) => until(() => f.evaluate().isEmpty == gone, '${gone ? 'Nuk u largua' : 'Nuk u shfaq'}: $f', s: s);

  Future<void> until(bool Function() ok, String what, {int s = 10}) async {
    final end = DateTime.now().add(Duration(seconds: s));
    while (!ok()) {
      if (DateTime.now().isAfter(end)) {
        await shot('gabim');
        fail('$what\nNë ekran: ${[for (final e in find.byType(Text).evaluate()) (e.widget as Text).data].nonNulls.take(70).join(' | ')}');
      }
      await tick();
    }
    await tick(250);
  }

  // Pjesët e faqes më poshtë ndërtohen vetëm kur arrihet te to, dhe në telefon tastiera e zhvendos faqen.
  Future<void> see(Finder f) async {
    for (var i = 0; i < 30 && f.evaluate().isEmpty; i++) {
      await tick(150);
      final list = find.descendant(of: find.byType(PageBody), matching: find.byType(Scrollable));
      if (i > 8 && find.byType(Dialog).evaluate().isEmpty && list.evaluate().isNotEmpty) await t.drag(list.first, const Offset(0, -350), warnIfMissed: false);
    }
    await wait(f);
    for (var i = 0; i < 20; i++) {
      await t.ensureVisible(f.last);
      await tick(200);
      if (f.hitTestable().evaluate().isNotEmpty) return;
    }
    // P.sh. një njoftim që kalon mbi butonin.
    await wait(f.hitTestable());
  }

  Future<void> tap(Finder f) async {
    await see(f);
    await t.tap(f.hitTestable().last);
    await tick(350);
  }

  Finder button(String label) => find.widgetWithText(Btn, label);
  Future<void> press(String label) => tap(button(label));
  Future<void> type(String label, String v) async {
    final f = find.byKey(ValueKey('f:$label'));
    await tap(f);
    await see(f);
    await t.enterText(f.hitTestable().last, v);
    await tick();
  }

  Future<void> choose(String label, String item) async {
    await tap(find.byWidgetPredicate((w) => w is Sel && w.label == label));
    await tick(400);
    for (var i = 0; i < 10 && find.text(item).hitTestable().evaluate().isEmpty; i++) {
      await t.drag(find.byType(Scrollable).last, const Offset(0, -200));
      await tick(250);
    }
    await t.tap(find.text(item).hitTestable().last);
    await tick(400);
  }

  Future<void> tab(String name) => tap(find.descendant(of: find.byType(Seg), matching: find.text(name)));
  Future<void> check(String label) => tap(find.byWidgetPredicate((w) => w is Check && w.label == label));
  Future<void> said(String text) => wait(find.textContaining(text));
  Future<void> shut() => tap(find.byTooltip('Mbyll'));
  Future<void> search(String name) async {
    await type('Kërko produktin', name.toLowerCase());
    await t.testTextInput.receiveAction(TextInputAction.done);
    await tick(300);
  }

  Future<void> go(String p) async {
    shell.page.value = p;
    await tick(400);
  }

  Future<void> scan(String c) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await tick();
    for (final ch in c.split('')) {
      await t.sendKeyEvent(LogicalKeyboardKey.digit8, character: ch);
    }
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await tick();
  }

  Future<void> start(String address, String name) async {
    await app.boot('${(await getTemporaryDirectory()).path}/$name-${DateTime.now().millisecondsSinceEpoch}.db');
    await t.pumpWidget(const app.MarketetOS());
    await type('Adresa e serverit', address);
    await press('Vazhdo');
  }

  Future<void> login(String user, String pass) async {
    await wait(find.text('Kyçuni'));
    await type('Përdoruesi', user);
    await type('Fjalëkalimi', pass);
    await press('Kyçu');
  }

  /// Super Admin-i: herën e parë lidh telefonin, herën tjetër hyn me kod rezervë dhe pajisja mbahet mend.
  static List<String> _spare = [];
  static bool _trusted = false;
  Future<void> admin(String pass) async {
    await login('admin', pass);
    if (_trusted) return wait(find.text('Marketet'));
    if (_spare.isEmpty) {
      await wait(find.text('Shërbimi i email-it'));
      await press('Më vonë');
      await phone();
    } else {
      await type('Kodi nga telefoni', _spare.first);
      await check('Mos e kërko kodin në këtë pajisje për 30 ditë');
      await press('Kyçu');
      _trusted = true;
    }
    await wait(find.text('Marketet'));
  }

  /// Hapi i telefonit: QR-ja, kodi, kodet rezervë. Kthen çelësin.
  Future<(String, List<String>)> phone({String? pass}) async {
    if (pass != null) await type('Fjalëkalimi im', pass);
    await press('Vazhdo');
    await see(find.textContaining('Ose shkruajeni me dorë'));
    final secret = t.widget<SelectableText>(find.byWidgetPredicate((w) => w is SelectableText && (w.data ?? '').startsWith('Ose'))).data!.split(': ').last;
    await type('2. Kodi 6-shifror që shfaqet', phoneCode(secret));
    await press('Ndize');
    final spare = await codes();
    _spare = session.superAdmin ? spare : _spare;
    return (secret, spare);
  }

  Future<List<String>> codes() async {
    await see(find.text('I ruajta kodet'));
    final l = t.widget<SelectableText>(find.byWidgetPredicate((w) => w is SelectableText && (w.data ?? '').contains('\n'))).data!.split('\n');
    expect(l.length, 10);
    await press('I ruajta kodet');
    return l;
  }

  Future<void> pin(String v) async {
    for (final d in [...v.split(''), 'Hap']) {
      await tap(find.byKey(ValueKey('pin:$d')));
    }
  }

  /// Të gjitha të dhënat për punën pa internet janë shkarkuar.
  /// Pas kyçjes hapet arka, ose kryefaqja për kë nuk shet. [name] është fillimi i emrit.
  Future<void> entered([String name = '']) => until(() => find.byTooltip('Dil').evaluate().isNotEmpty && session.me.s('name').startsWith(name), 'Nuk u kyç $name', s: 15);

  Future<void> ready() async {
    await until(() => local.db.select("select 1 from cache where user_id = ? and path like '/dashboard%'", [session.uid]).isNotEmpty && (!session.can('pos.sell') || local.db.select('select 1 from catalog').isNotEmpty), 'Të dhënat nuk u shkarkuan', s: 25);
    // Pjesët e fundit të shkarkimit.
    await tick(2500);
  }
}

extension Or on Finder {
  Finder or(Finder o) => find.byElementPredicate((e) => evaluate().contains(e) || o.evaluate().contains(e));
}

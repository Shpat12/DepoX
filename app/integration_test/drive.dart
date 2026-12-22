// Mjetet e përbashkëta të provave: kablloja e rrjetit dhe prekja e ekranit si një njeri.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/main.dart' as app;
import 'package:marketetos/shell.dart' as shell;
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';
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

  Future<void> pin(String v) async {
    for (final d in [...v.split(''), 'Hap']) {
      await tap(find.byKey(ValueKey('pin:$d')));
    }
  }

  /// Të gjitha të dhënat për punën pa internet janë shkarkuar.
  Future<void> ready() async {
    await until(() => local.db.select("select 1 from cache where user_id = ? and path like '/dashboard%'", [session.uid]).isNotEmpty && (!session.can('pos.sell') || local.db.select('select 1 from catalog').isNotEmpty), 'Të dhënat nuk u shkarkuan', s: 25);
    // Pjesët e fundit të shkarkimit.
    await tick(2500);
  }
}

extension Or on Finder {
  Finder or(Finder o) => find.byElementPredicate((e) => evaluate().contains(e) || o.evaluate().contains(e));
}

// Super Admin-i krijon një market, pastaj pronari i ri kyçet dhe e ndryshon fjalëkalimin.
// Me SERVER=127.0.0.1 pas Caddy-t provohet edhe dritarja e certifikatës lokale.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/main.dart' as app;
import 'package:marketetos/ui.dart' show Btn;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

const server = String.fromEnvironment('SERVER', defaultValue: 'localhost:8080'), pass = String.fromEnvironment('ADMIN', defaultValue: 'prove-1234'), shots = String.fromEnvironment('SHOTS');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('admini krijon market', (t) async {
    Future<void> wait(Finder f) async {
      final end = DateTime.now().add(const Duration(seconds: 10));
      while (f.evaluate().isEmpty) {
        if (DateTime.now().isAfter(end)) fail('Nuk u shfaq: $f\n${[for (final e in find.byType(Text).evaluate()) (e.widget as Text).data].nonNulls.take(60).join(' | ')}');
        await t.pump(const Duration(milliseconds: 60));
      }
      await t.pump(const Duration(milliseconds: 350));
    }

    Future<void> type(String label, String v) async {
      final f = find.byKey(ValueKey('f:$label'));
      await wait(f);
      await t.ensureVisible(f.last);
      await t.pump(const Duration(milliseconds: 150));
      await t.tap(f.last);
      await t.pump(const Duration(milliseconds: 150));
      await t.enterText(f.last, v);
    }

    Future<void> press(String label) async {
      final f = find.widgetWithText(Btn, label);
      await wait(f);
      await t.ensureVisible(f.last);
      await t.pump(const Duration(milliseconds: 150));
      await t.tap(f.last);
      await t.pump(const Duration(milliseconds: 350));
    }

    Future<void> shot(String n) async {
      if (shots.isNotEmpty) await Process.run('import', ['-window', 'root', '$shots/$n.png']);
    }

    await app.boot('${(await getTemporaryDirectory()).path}/admin-${DateTime.now().millisecondsSinceEpoch}.db');
    await t.pumpWidget(const app.MarketetOS());
    await type('Adresa e serverit', server);
    await press('Vazhdo');
    if (const bool.fromEnvironment('TLS')) {
      await wait(find.text('Server në rrjetin tuaj'));
      await shot('10-certifikata');
      await press('Po, është serveri im');
    }
    await type('Përdoruesi', 'admin');
    await type('Fjalëkalimi', pass);
    await press('Kyçu');
    await wait(find.text('Marketet'));
    final user = 'prova${DateTime.now().millisecondsSinceEpoch}';
    await press('Market i ri');
    for (final e in {'Emri i marketit': 'Market $user', 'Pronari': 'Pronar Prova', 'Përdoruesi i pronarit': user, 'Fjalëkalimi fillestar': 'fillestar-1'}.entries) {
      await type(e.key, e.value);
    }
    await press('Krijo marketin');
    while (find.text('Krijo marketin').evaluate().isNotEmpty) {
      await t.pump(const Duration(milliseconds: 60));
    }
    await wait(find.text('Market $user'));
    await shot('11-admin');
    await t.tap(find.text('Market $user'));
    await wait(find.text('Regjistro pagesë abonimi'));
    await type('Shuma', '20');
    await press('Regjistro dhe zgjat');
    await wait(find.textContaining('Abonimi vlen deri më'));
    await shot('12-abonimi');
    await t.tap(find.byTooltip('Mbyll').last);
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.byTooltip('Dil').last);

    await type('Përdoruesi', user);
    await type('Fjalëkalimi', 'fillestar-1');
    await press('Kyçu');
    await wait(find.textContaining('fjalëkalim'));
    await shot('13-fjalekalimi');
    expect(find.text('Shitjet sot'), findsNothing);
    expect(t.takeException(), isNull);
  }, timeout: const Timeout(Duration(minutes: 3)));
}

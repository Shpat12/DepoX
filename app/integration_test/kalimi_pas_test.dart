// Përditësimi pa humbje, pjesa 2: i njëjti skedar i pajisjes hapet nga një version tjetër, dhe krahasohet me pritet.json. Shih kalimi_para_test.dart.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/main.dart' as app;

import 'drive.dart';

const _dir = String.fromEnvironment('DOSJA'), _port = int.fromEnvironment('PORTA');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('pas', (t) async {
    final d = Drive(t), wire = Wire()..port = _port, want = J.of(jsonDecode(File('$_dir/pritet.json').readAsStringSync()));
    await app.boot('$_dir/m.db');
    await t.pumpWidget(const app.MarketetOS());
    await d.tick(1500);
    await d.pin('2580'); // PIN-i i vjetër vlen, pa server dhe pa fjalëkalim
    await d.wait(find.byTooltip('Dil'));
    expect(session.me.s('username'), 'pronari');
    expect((local.get('printMode'), local.get('printerIp'), local.get('theme')), ('net', '10.9.8.7', 'dark'));
    expect(jsonEncode(local.json(session.own('cart'))), jsonEncode(want.m['cart']), reason: 'shporta e papaguar');
    final q = offline.of(session.businessId);
    expect([for (final x in q) (x.id, x.kind, x.path, x.title, x.total, jsonEncode(x.payload), x.createdAt)],
        [for (final x in want.l('queue')) (x.s('id'), x.s('kind'), x.s('path'), x.s('title'), x.nn('total'), jsonEncode(x.m['payload']), x.s('at'))]);
    d.step('kyçja, PIN-i, cilësimet, shporta dhe ${q.length} veprimet janë aty');

    await wire.plug();
    await d.until(() => api.online.value && offline.of(session.businessId).isEmpty, 'Radha nuk u dërgua', s: 60);
    d.step('gjithçka u dërgua');
    // Shporta mbetet edhe pas dërgimit.
    expect(jsonEncode(local.json(session.own('cart'))), jsonEncode(want.m['cart']));
    await d.go('pos');
    await d.wait(find.textContaining('4,08')); // 1,70 + 2 × 1,19
    d.step('arka hapet me shportën');
  }, timeout: const Timeout(Duration(minutes: 5)));
}

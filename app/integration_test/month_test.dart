// Pas simulimit 40-ditor: shifrat që sheh pronari në ekran janë ato të llogarisë së pavarur (simulimi/simulo.py).
// Aplikacioni niset me të njëjtën orë të përshpejtuar si serveri.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/money.dart';
import 'package:marketetos/ui.dart' hide fail;

import 'drive.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('pas 40 ditësh', (t) async {
    final d = Drive(t), all = jsonDecode(File(const String.fromEnvironment('EXPECTED')).readAsStringSync()) as Map;
    double n(J m, String k) => double.parse(m.s(k).isEmpty ? '0' : m.s(k));
    await d.start(server, 'muaji');
    for (final e in all.values) {
      final m = J.of(e);
      await d.login(m.s('user'), m.s('password'));
      await d.said('Mirë se erdhe');
      await d.see(find.text('Shitjet gjithsej'));
      await d.see(find.text(money(n(m, 'revenue'))));
      await d.shot('50-${m.s('user')}');
      await d.go('finance');
      await d.see(find.text('Pasqyra e fitimit'));
      await d.go('reports');
      await d.tab('Viti');
      await d.see(find.text('Pasqyra e vitit 2027'));
      await d.see(find.byType(Stats));
      // Karta e parë: viti i ri, dhe poshtë saj krejt viti i kaluar.
      final stat = t.widget<Stats>(find.byType(Stats).first).items.first, years = [parseNum('${stat.value}')!, parseNum(stat.sub!.split(': ').last)!];
      await d.shot('51-viti-${m.s('user')}');
      expect(cents(years[0]) + cents(years[1]), cents(n(m, 'revenue')), reason: '2026 + 2027 për ${m.s('name')}');
      d.step('${m.s('name')}: ${money(n(m, 'revenue'))} në kryefaqe; 2026 ${money(years[1])} + 2027 ${money(years[0])}');
      await d.go('home');
      await d.tap(find.byTooltip('Dil'));
    }
  }, timeout: const Timeout(Duration(minutes: 8)));
}

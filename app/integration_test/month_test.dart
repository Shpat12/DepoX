// Pas simulimit 40-ditor (simulimi/simulo.py): shifrat në ekran janë ato të llogarisë së pavarur.
// Serveri ka orën e simulimit dhe pajisja orën e vërtetë, prandaj provohet edhe paralajmërimi për orën e gabuar.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/money.dart';
import 'package:marketetos/core/session.dart';

import 'drive.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('pas 40 ditësh', (t) async {
    final d = Drive(t), all = jsonDecode(File(const String.fromEnvironment('EXPECTED')).readAsStringSync()) as Map;
    await d.start(server, 'muaji');
    const rounds = int.fromEnvironment('ROUNDS', defaultValue: 1);
    for (final e in [for (var i = 0; i < rounds; i++) ...all.values]) {
      final m = J.of(e), total = money(double.parse(m.s('revenue')));
      await d.login(m.s('user'), m.s('password'));
      await d.entered();
      if (api.skew.value.inMinutes.abs() >= 5) await d.said('Ora e kësaj pajisjeje është');
      await d.shot('50-${m.s('user')}');
      final year = J.of(await api.call('/reports/year?year=2026')).j('total');
      await d.go('reports');
      await d.see(find.text('Shitjet gjithsej'));
      await d.see(find.text(total));
      // Faqja u rrëshqit deri te shuma: skeda lart gjendet kur ajo hapet përsëri.
      await d.go('home');
      await d.go('reports');
      await d.tab('Viti');
      await d.see(find.text('Pasqyra e vitit 2026'));
      for (final k in ['revenue', 'vat', 'netProfit']) {
        await d.see(find.text(money(year.n(k))));
      }
      await d.shot('51-viti-${m.s('user')}');
      d.step('${m.s('name')}: $total te raportet, viti 2026 ${money(year.n('revenue'))}');
      await d.go('home');
      await d.tap(find.byTooltip('Dil'));
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}

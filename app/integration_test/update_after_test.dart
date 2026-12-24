// Versioni i ri pas përditësimit: databaza e enkriptuar e versionit të vjetër hapet dhe nuk ka humbur asgjë.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/main.dart' as app;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('pas përditësimit', (t) async {
    await app.boot();
    expect(local.get('prova'), 'mbeta');
    expect(local.locked, isEmpty);
    debugPrint('PROVA të dhënat mbetën (${await updater.current()})');
  });
}

// Përditësimi i vërtetë, me instaluesin e sistemit. E nis perditesimi.yml; te Android-i dritaret i prek packaging/perditesimi/android.py.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/api.dart' show Fail;
import 'package:marketetos/core/session.dart';
import 'package:marketetos/main.dart' as app;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('përditësimi i vërtetë', (t) async {
    await app.boot();
    local.set('prova', 'mbeta');
    Future<String> attempt() async {
      try {
        await updater.install((await updater.check())!);
        return 'pa gabim';
      } on Fail catch (e) {
        return e.message;
      }
    }

    if (updater.platform == 'android') {
      final good = updater.sites, one = good.single;
      debugPrint('PROVA anulo');
      expect(await attempt(), contains('u anulua'));
      debugPrint('PROVA u anulua');
      updater.sites = [(list: '${one.list}-gabim', files: one.files)];
      final said = await attempt();
      debugPrint('PROVA çelësi tjetër: $said');
      expect(said, contains('çelës tjetër'));
      debugPrint('PROVA u refuzua');
      updater.sites = good;
    }
    debugPrint('PROVA fundi: ${await attempt()}');
  }, timeout: const Timeout(Duration(minutes: 8)));
}

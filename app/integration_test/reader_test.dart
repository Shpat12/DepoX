// Pajisje me pak memorie: fatura lexohet nga serveri i vërtetë, pastaj nga një pajisje tjetër në rrjet pa server, dhe në fund nga askush.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/api.dart' show Api;
import 'package:marketetos/core/lan.dart';
import 'package:marketetos/core/local.dart';
import 'package:marketetos/core/offline.dart';
import 'package:marketetos/core/read.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/files.dart';

import 'drive.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('kush e lexon foton', (t) async {
    final d = Drive(t), wire = Wire();
    final Uint8List photo = File('test/fatura/foto.jpg').readAsBytesSync();
    Future<void> read({bool first = false}) async {
      await d.go('home');
      await d.go('supply');
      pickDoc = (_) async => (name: 'fatura.jpg', bytes: photo);
      await d.press('Prano mall');
      await d.press('Lexo nga fatura (PDF ose foto)');
      if (find.text('Zgjidh nga telefoni').evaluate().isNotEmpty) await d.press('Zgjidh nga telefoni');
      if (first) await d.press('Ndize');
    }

    await wire.plug();
    await d.start('127.0.0.1:${wire.port}', 'lexuesi');
    await d.login('depoisti', 'demo1234');
    await d.said('Mirë se erdhe');
    await d.ready();
    photoReader.memory = () => 200;

    await read(first: true);
    await d.wait(find.text('Kontrolloni faturën'), s: 60);
    await d.wait(find.textContaining('7 rreshta të lexuar'));
    await d.said('Faturën e lexoi serveri');
    d.step('serveri e lexon për telefonin e dobët');
    await d.shut();
    await d.shut();

    await lan.hello();
    final l2 = await Local.open(':memory:');
    l2.setJson('lanKey:${session.businessId}', local.json('lanKey:${session.businessId}'));
    final a2 = Api(l2), n2 = Lan(l2, a2, Offline(l2, a2))..user = 'Zyra';
    PhotoReader(l2, a2, n2);
    a2.online.value = false;
    await n2.start(session.businessId);
    n2.manual = ['127.0.0.1:${lan.port}'];
    await d.until(() => lan.near.isNotEmpty, 'pajisja e dytë nuk u gjet', s: 20);
    await wire.cut();
    await api.call('/info').then((_) {}, onError: (_) {});
    await read();
    await d.wait(find.text('Kontrolloni faturën'), s: 60);
    await d.wait(find.textContaining('7 rreshta të lexuar'));
    await d.said('(Zyra)');
    d.step('pa server e lexon pajisja tjetër në rrjet');
    await d.shut();
    await d.shut();

    await n2.stop();
    await read();
    await d.said('Kjo pajisje nuk ka memorie të lirë');
    expect(find.text('Kontrolloni faturën'), findsNothing);
    d.step('askush: thuhet arsyeja dhe pranimi vazhdon me dorë');
  });
}

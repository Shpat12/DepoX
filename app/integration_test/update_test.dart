// Butoni «Përditëso»: njoftimi, pengesat dhe shkarkimi, me një faqe të rreme versionesh. Instaluesi vetë provohet te perditesimi.yml.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/ui.dart' hide fail;

import '../test/releases.dart';
import 'drive.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('përditësimi', (t) async {
    final d = Drive(t), wire = Wire(), web = Releases(), ran = <File>[];
    Finder btn(String s) => find.byWidgetPredicate((w) => w is Btn && w.label == s);
    await web.up();
    await wire.plug();
    await d.start('127.0.0.1:${wire.port}', 'perditesimi');
    updater
      ..platform = 'windows'
      ..site = web.site
      ..files = web.files
      ..launch = (f) async => ran.add(f);
    await d.login('arketari', 'demo1234');
    await d.said('Mirë se erdhe');
    await d.ready();
    await d.go('settings');
    await d.press('Shiko për version të ri');
    await d.said('Keni versionin e fundit');

    web.add('9.1.0');
    local.set('updateSeen', null);
    await updater.check();
    await d.go('home');
    await d.wait(find.textContaining('Ka version të ri: 9.1.0'));
    await d.go('pos');
    expect(find.textContaining('Ka version të ri'), findsNothing);
    d.step('njoftimi shihet, por jo te arka');

    // Arka e hapur në këtë pajisje e ndalon.
    for (final r in local.db.select('select store_id, v from catalog')) {
      final open = J.of(jsonDecode(r['v'] as String)).l('registers').where((x) => x.has('shiftId')).firstOrNull;
      if (open != null) local.set('register:${r['store_id']}', open.s('id'));
    }
    await d.go('home');
    await d.press('Përditëso');
      await d.wait(find.textContaining('është e hapur në këtë pajisje'));
      expect(t.widget<Btn>(btn('Përditëso tani')).onTap, isNull);
      d.step('arka e hapur e ndalon');
      await d.press('Mbyll');
      for (final r in local.db.select('select store_id from catalog')) {
        local.set('register:${r['store_id']}', null);
      }
      await d.press('Përditëso');
    web.corrupt = true;
    await d.press('Përditëso tani');
    await d.said('nuk është ai që u publikua');
    expect(ran, isEmpty);
    web
      ..corrupt = false
      ..slow = true;
    await d.press('Përditëso tani');
    await d.wait(find.textContaining('Po shkarkohet:'));
    await d.shot('perditesimi');
    await d.until(() => ran.isNotEmpty, 'instaluesi nuk u nis', s: 20);
    expect(ran.single.lengthSync(), web.body.length);
    d.step('shkarkohet, kontrollohet dhe niset');
    await d.press('Mbyll');
    await d.press('Më vonë');
    expect(find.textContaining('Ka version të ri'), findsNothing);
    await d.go('settings');
    await d.press('Shiko për version të ri');
    await d.wait(find.text('Versioni 9.1.0'));
    d.step('«Më vonë» e hesht, Cilësimet e gjejnë përsëri');
  });
}

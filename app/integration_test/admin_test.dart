// Super Admin-i: të gjitha veprimet, dhe çfarë sheh pronari pas secilit prej tyre.
// Me TLS=true dhe SERVER=127.0.0.1 pas Caddy-t provohet edhe dritarja e certifikatës lokale.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/dates.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/session.dart';

import 'drive.dart';

const pass = String.fromEnvironment('ADMIN', defaultValue: 'prove-1234');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Super Admin-i', (t) async {
    final d = Drive(t);
    await d.start(server, 'admin');
    if (const bool.fromEnvironment('TLS')) {
      await d.wait(find.text('Server në rrjetin tuaj'));
      await d.shot('10-certifikata');
      await d.press('Po, është serveri im');
    }
    Future<void> admin() => d.admin(pass);

    Future<void> out() => d.tap(find.byTooltip('Dil'));

    await admin();
    final user = 'prova${DateTime.now().millisecondsSinceEpoch}', name = 'Market $user';
    Future<J> market() async => J.list(await api.call('/admin/businesses')).firstWhere((b) => b.s('name') == name);

    await d.press('Market i ri');
    for (final e in {'Emri i marketit': name, 'Pronari': 'Pronar Prova', 'Telefoni': '+383 44 1', 'Adresa': 'Rr. A', 'Përdoruesi i pronarit': user, 'Fjalëkalimi fillestar': 'fillestar-1', 'Muaj prove': '2'}.entries) {
      await d.type(e.key, e.value);
    }
    await d.press('Krijo marketin');
    await d.said('Marketi u krijua.');
    await d.said('Fjalëkalimi: fillestar-1');
    await d.press('E ruajta');
    final until = (await market()).s('paidUntil');
    expect(until.compareTo(today(58)), greaterThan(0));
    await d.type('Marketi ose pronari', 'nuk ekziston');
    await d.wait(find.text(name), gone: true);
    await d.type('Marketi ose pronari', user);
    await d.wait(find.text(name));
    await d.shot('11-admin');
    d.step('marketi i ri me dy muaj prove, kërkimi');

    await d.tap(find.text(name));
    await d.type('Muaj', '3');
    await d.type('Shuma', '20');
    await d.type('Shënim', 'Faturë 1');
    await d.press('Regjistro dhe zgjat');
    await d.said('Abonimi vlen deri më');
    await d.wait(find.text('20,00 €'));
    await d.shot('12-abonimi');
    expect(DateTime.parse((await market()).s('paidUntil')).difference(DateTime.parse(until)).inDays, inInclusiveRange(88, 93));
    d.step('abonimi zgjatet nga data ku mbaronte');
    await d.shut();
    await out();

    // Pronari zgjedh fjalëkalimin e vet dhe hyn.
    Future<void> choosePassword(String from, String to) async {
      await d.wait(find.text('Zgjidhni fjalëkalimin tuaj'));
      expect(find.text('Shitjet sot'), findsNothing);
      await d.type('Fjalëkalimi aktual', from);
      await d.type('Fjalëkalimi i ri', to);
      await d.type('Përsërite', to);
      await d.press('Ndrysho fjalëkalimin');
      await d.wait(find.text('Kyçja me dy hapa'));
      await d.press('Më vonë');
      await d.said('Mirë se erdhe');
    }

    await d.login(user, 'fillestar-1');
    await choosePassword('fillestar-1', 'dielli mbi mal');
    d.step('pronari i ri: fjalëkalimi i vet dhe paneli');
    await out();

    await admin();
    await d.tap(find.text(name));
    await d.press('Fjalëkalim i ri për pronarin');
    await d.type('Fjalëkalimi i përkohshëm (së paku 8 shenja)', 'perkohsisht-7');
    await d.press('Vendos');
    await d.said('Fjalëkalimi u vendos.');
    await d.press('E ruajta');
    await d.shut();
    await out();
    await d.login(user, 'dielli mbi mal');
    await d.wait(find.textContaining('gabuar').or(find.textContaining('gabim')));
    await d.login(user, 'perkohsisht-7');
    await choosePassword('perkohsisht-7', 'hëna mbi det');
    d.step('fjalëkalimi i ri i pronarit: i vjetri nuk vlen më');
    await out();

    await admin();
    await d.tap(find.text(name));
    await d.press('Çaktivizo marketin');
    await d.press('Çaktivizo');
    await d.wait(find.text('Çaktivizuar'));
    expect((await market()).s('status'), 'suspended');
    await out();
    await d.login(user, 'hëna mbi det');
    await d.said('është çaktivizuar');
    await d.shot('13-caktivizuar');
    await admin();
    await d.tap(find.text(name));
    await d.press('Aktivizo marketin');
    await d.press('Aktivizo');
    await d.wait(find.text('Çaktivizuar'), gone: true);
    await out();
    await d.login(user, 'hëna mbi det');
    await d.said('Mirë se erdhe');
    d.step('çaktivizimi e nxjerr pronarin, aktivizimi e kthen');
    await out();

    await admin();
    await d.tap(find.byTooltip('Siguria'));
    await d.wait(find.text('Kyçja me dy hapa'));
    await d.see(find.text('Fjalëkalimi im'));
    await d.shot('14-siguria');
    await d.shut();
    d.step('siguria e Super Adminit');
  }, timeout: const Timeout(Duration(minutes: 5)));
}

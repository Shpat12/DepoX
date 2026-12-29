// 1.8.0: importi i klientëve dhe distributorëve, kujtesa e borxhit, orët, rrogat dhe paradhëniet.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/dates.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/message.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/files.dart';
import 'package:marketetos/pages/hours.dart';
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';

import 'drive.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('njerëzit', (t) async {
    final d = Drive(t), wire = Wire(), opened = <Uri>[];
    var works = true;
    openLink = (u) async {
      opened.add(u);
      return works;
    };
    Future<List<J>> rows(String path) async => J.list(await api.call(path));
    Future<void> online(String why) => d.until(() => api.online.value && !offline.waiting(session.businessId), why, s: 40);
    void file(String name, String text) => pickDoc = (_) async => (name: name, bytes: utf8.encode(text));

    await wire.plug();
    await d.start('127.0.0.1:${wire.port}', 'njerezit');
    await d.login('pronari', 'demo1234');
    await d.ready();

    /* ── Importi ── */
    await d.go('customers');
    final before = (await rows('/customers')).length;
    file('fletorja.csv', 'Klienti;Telefoni;Borxhi\nTeuta Prova;044 222 333;25,50\nPa Telefon;;5\nAgim Berisha;;900\nGabim;;abc\n');
    await d.press('Importo');
    await d.press('Zgjidh skedarin');
    await d.see(find.text('2 hyjnë, 1 ekzistojnë dhe nuk preken, 1 me gabime.'));
    await d.shot('n1-importi');
    await d.press('Importo 2, borxhi 30,50 €');
    await d.said('1 rreshta me gabime mbeten jashtë');
    await d.press('Po, vazhdo');
    await d.said('Hynë 2');
    expect((await rows('/customers')).length, before + 2);
    d.step('importi i klientëve me gabime dhe me një që ekziston');

    /* ── Kujtesa ── */
    await d.see(find.text('Teuta Prova'));
    await d.tap(find.text('Teuta Prova'));
    await d.press('Dërgo kujtesën');
    await d.wait(find.byKey(const ValueKey('f:Mesazhi')));
    expect(t.widget<TextField>(find.byKey(const ValueKey('f:Mesazhi'))).controller!.text, contains('borxhi juaj është 25,50 €'));
    await d.shot('n2-kujtesa');
    await d.press('WhatsApp');
    expect(opened.single.toString(), startsWith('https://wa.me/38344222333?text=P'));
    await d.see(find.textContaining('Kujtesa e fundit'));
    // Viber-i nuk është i instaluar: teksti kopjohet dhe dritarja mbetet.
    works = false;
    await d.press('Dërgo kujtesën');
    await d.press('Viber');
    await d.said('nuk u hap në këtë pajisje');
    expect(opened.last.toString(), 'viber://chat?number=%2B38344222333');
    works = true;
    await d.tap(find.byTooltip('Mbyll').last);
    await d.shut();
    await d.see(find.text('Pa Telefon'));
    await d.tap(find.text('Pa Telefon'));
    await d.press('Dërgo kujtesën');
    await d.see(find.textContaining('Nuk ka numër telefoni'));
    expect(find.text('WhatsApp'), findsNothing);
    await d.press('Kopjo');
    await d.shut();
    d.step('kujtesa: WhatsApp, Viber që mungon, pa telefon');

    await d.press('Importo');
    await d.see(find.text('Importet e fundit'));
    await d.press('Kthe mbrapsht');
    await d.tap(find.widgetWithText(Btn, 'Kthe mbrapsht').last);
    await d.said('2 u hoqën');
    expect((await rows('/customers')).length, before);
    await d.shut();
    await d.go('supply');
    await d.tab('Distributorët dhe borxhet');
    file('firmat.csv', 'Firma;NUI;Nr. i TVSH-së;Borxhi\nFirma Prova;810000009;330000009;1.200,00\n');
    await d.press('Importo');
    await d.press('Zgjidh skedarin');
    await d.press('Importo 1, borxhi 1.200,00 €');
    await d.said('Hynë 1');
    final firm = (await rows('/supply/suppliers')).firstWhere((s) => s.s('name') == 'Firma Prova');
    expect((firm.n('debt'), firm.s('vatNumber')), (1200, '330000009'));
    d.step('importi i klientëve kthehet mbrapsht, distributorët hyjnë me borxhin');

    /* ── Rroga ── */
    await d.go('staff');
    await d.tab('Orët dhe rrogat');
    await d.see(find.text('Arta Krasniqi'));
    await d.tap(find.text('Arta Krasniqi'));
    await d.press('Shkruaj rrogën');
    await d.type('Shuma në muaj', '5');
    await d.press('Ruaj');
    await d.said('A mos është pagesa për orë?');
    await d.press('Anulo');
    await d.type('Shuma në muaj', '500');
    await d.press('Ruaj');
    await d.wait(find.text('Ndrysho rrogën'));
    await d.press('Shto orë');
    await d.type('Hyrja', '8');
    await d.type('Dalja', '16:30');
    await d.press('Ruaj');
    await d.said('Shkruani orën si 08:00');
    // Dje, që dalja të mos bjerë në të ardhmen.
    await d.type('Hyrja', '00:00');
    await d.type('Dalja', '00:01');
    await d.press('Ruaj');
    await d.said('Orët u ruajtën');
    await d.see(find.text('Ndrysho rrogën'));
    await d.press('Jep paradhënie');
    await d.type('Shuma', '100');
    await d.choose('Paguar me', 'Bankë');
    await d.shot('n3-paradhenia');
    await d.press('Regjistro');
    await d.said('Pagesa u regjistrua te shpenzimet');
    await d.see(find.text('400,00 €'));
    await d.shot('n4-rroga');
    await d.press('Paguaj rrogën');
    await d.type('Shuma', '450');
    await d.press('Regjistro');
    await d.said('i takojnë edhe 400,00 €');
    await d.press('Anulo');
    await d.type('Shuma', '400');
    await d.choose('Paguar me', 'Bankë');
    await d.press('Regjistro');
    await d.until(() => find.widgetWithText(Btn, 'Paguaj rrogën').evaluate().map((e) => e.widget as Btn).every((b) => b.onTap == null), 'Rroga e paguar kërkohet përsëri');
    await d.shut();
    final spent = [for (final e in await rows('/expenses?from=${today()}&to=${today()}')) if (e.s('category') == 'Pagat') e.n('amount')]..sort();
    expect(spent, [100, 400]);
    d.step('rroga, orët me dorë, paradhënia dhe pagesa e fundit');

    /* ── Punëtori shënon vetë ── */
    await d.tap(find.byTooltip('Dil'));
    await d.login('arketari', 'demo1234');
    await d.entered('Arta');
    await d.ready();
    await d.go('home');
    expect(session.can('staff.pay'), isFalse);
    await d.press('Fillo punën');
    await d.said('Fillimi i punës u shënua');
    await d.see(find.textContaining('Në punë prej'));
    await d.shot('n5-punetori');
    await wire.cut();
    await d.press('Mbaro punën');
    await d.tap(find.widgetWithText(Btn, 'Mbaro punën').last);
    await d.said('Dërgohet kur të kthehet interneti');
    await d.see(find.text('Puna ende nuk ka filluar'));
    await wire.plug();
    await online('Dalja nuk u dërgua');
    expect(J.of(await api.call('/staff/clock')).sn('since'), isNull);
    d.step('arkëtari shënon hyrjen, dhe daljen pa internet');
    expect(lastMonths(1).single.$1, '${today().substring(0, 8)}01');
  }, timeout: const Timeout(Duration(minutes: 9)));
}

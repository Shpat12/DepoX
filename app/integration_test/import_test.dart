// Importi nga një program tjetër: Excel me rreshta të tepërt sipër, kolona me dorë, gabimet, kthimi mbrapsht.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/files.dart';
import 'package:marketetos/ui.dart' hide fail;

import 'drive.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('importi', (t) async {
    final d = Drive(t);
    Future<List<J>> products() async => J.list(await api.call('/products?storeId=${session.store.s('id')}'));
    Future<J> product(String n) async => (await products()).firstWhere((p) => p.s('name') == n);
void give(String name, Uint8List b) => pickDoc = (_) async => (name: name, bytes: b);
    Finder row(int n) => find.byKey(ValueKey('rreshti:$n'));
    Future<void> open() async {
      await d.press('Importo');
      await d.press('Zgjidh skedarin');
      await d.wait(find.text('Skedar tjetër'));
    }

    await d.start(server, 'importi');
    await d.login('pronari', 'demo1234');
    await d.said('Mirë se erdhe');
    await d.ready();
    await d.go('products');
    final before = (await products()).length;

    give('artikujt.xlsx', File('test/tabela/a.xlsx').readAsBytesSync());
    await open();
    await d.wait(find.textContaining('12 të reja, 0 përditësohen'));
    await d.shot('importi-1');
    await d.press('Importo 12 produkte');
    await d.said('12 të reja, 0 të përditësuara');
    expect((await products()).length, before + 12);
    d.step('Excel me tre rreshta sipër: gjithçka u gjet vetë');

    // Pa tituj, me emrin në një kolonë që programi nuk e di: përdoruesi e tregon vetë.
    give('lista.txt', utf8.encode('Dyqani im\nLista\n1;1,10;3830001000097;0,80;Oriz i ri;4\n2;2,20;;1,50;Produkt fare i ri;7\n3;x;;1;Pa çmim;1\n'));
    await open();
    await d.tap(row(2));
    await d.wait(find.textContaining('me gabime'));
    await d.tap(row(3));
    await d.choose('Kolona 2', 'Çmimi i shitjes');
    await d.choose('Kolona 5', 'Emri');
    await d.choose('Kolona 6', 'Stoku');
    await d.choose('Kolona 4', 'Çmimi i blerjes');
    await d.wait(find.textContaining('1 të reja, 1 përditësohen, 1 me gabime'));
    await d.shot('importi-2');
    await d.press('Rregullo');
    await d.type('Çmimi i shitjes', '3,50');
    await d.tap(find.widgetWithText(Btn, 'Rregullo').last);
    await d.wait(find.textContaining('2 të reja, 1 përditësohen'));
    final rice = await product('Oriz 1kg');
    await d.press('Importo 3 produkte');
    await d.said('2 të reja, 1 të përditësuara');
    final now = await product('Oriz i ri');
    expect((now.s('id'), now.n('salePrice'), now.n('qty')), (rice.s('id'), 1.1, rice.n('qty')), reason: 'stoku i produktit që ekziston nuk preket');
    expect((await product('Pa çmim')).n('salePrice'), 3.5);
    d.step('rreshti i parë dhe kolonat me dorë, gabimi rregullohet aty');

    await open();
    await d.wait(find.textContaining('0 të reja, 2 përditësohen, 1 me gabime'));
    await d.shut();
    d.step('i njëjti format mbahet mend, dhe produktet pa barkod nuk shtohen dy herë');

    give('shtrenjte.csv', utf8.encode('Emri;Barkodi;Çmimi\nOriz i ri;3830001000097;110\n'));
    await open();
    await d.press('Importo 1 produkte');
    await d.said('pesë herë ose më shumë');
    await d.tap(find.widgetWithText(Btn, 'Anulo').last);
    await d.shut();
    d.step('çmimi njëqind herë më i madh pyetet');

    await d.press('Importo');
    await d.tap(find.widgetWithText(Btn, 'Kthe mbrapsht').first);
    await d.tap(find.widgetWithText(Btn, 'Kthe mbrapsht').last);
    await d.said('2 u hoqën, 1 u kthyen');
    await d.shut();
    expect((await product('Oriz 1kg')).n('salePrice'), rice.n('salePrice'));
    expect((await products()).length, before + 12);
    d.step('importi u kthye mbrapsht');

    give('fatura.pdf', utf8.encode('%PDF-1.7 x'));
    await d.press('Importo');
    await d.press('Zgjidh skedarin');
    await d.said('Ky është PDF');
    await d.shut();
    d.step('skedari i gabuar thotë pse');
  });
}

// «Prano mallin»: skanimi me kamerë, produkti dhe distributori i ri pa dalë nga pranimi; pastaj inventari dhe porosia.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/pages/supply.dart';
import 'package:marketetos/scanner.dart';
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';

import 'drive.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('pranimi me kamerë dhe distributori i ri', (t) async {
    final cam = FakeCamera.on(), wire = Wire(), d = Drive(t);
    Future<void> see(String code) async {
      cam.see(code);
      await d.tick(400);
    }

    Future<void> camera() async {
      await d.tap(find.byTooltip('Skano me kamerë'));
      await d.wait(find.byType(Scanner));
    }

    Future<List<J>> rows(String path) async => J.list(await api.call(path));
    Future<double> stock(String n) async => (await rows('/products?storeId=${session.store.s('id')}')).firstWhere((p) => p.s('name') == n).n('qty');
    Future<void> newSupplier() async {
      await d.tap(find.byWidgetPredicate((w) => w is Sel && w.label == 'Distributori'));
      await d.tick(400);
      await t.tap(find.text('+ Distributor i ri').hitTestable().last);
      await d.tick(500);
    }

    String chosen() => t.widget<Sel>(find.byWidgetPredicate((w) => w is Sel && w.label == 'Distributori')).value;
    String qtyOf(String n) => t.widget<Cell>(find.byWidgetPredicate((w) => w is Cell && w.label == 'Sasia: $n').last).value;

    await wire.plug();
    await d.start('127.0.0.1:${wire.port}', 'pranimi');
    await d.login('depoisti', 'demo1234');
    await d.said('Mirë se erdhe');
    await d.ready();
    await d.go('supply');
    final cola = await stock('Coca-Cola 1.5L');
    await d.press('Prano mall');

    await camera();
    await see('5449000000439');
    await see('3830001000011');
    await d.tick(1700);
    await see('5449000000439');
    await d.wait(find.descendant(of: find.byType(Dialog).last, matching: find.text('2 copë')));
    await d.tap(find.byWidgetPredicate((w) => w is IcoBtn && w.label == 'Shto: Coca-Cola 1.5L'));
    await d.shot('pranimi-kamera');
    await see('8690000000012');
    await d.wait(find.textContaining('nuk është në katalog'));
    await d.shot('pranimi-panjohur');
    await d.press('Krijo produkt me këtë barkod');
    await d.wait(find.text('Produkt i ri'));
    expect(find.text('Stoku fillestar'), findsNothing, reason: 'stoku hyn me pranimin, jo dy herë');
    await d.type('Emri', 'Prova nga kamera');
    await d.type('Çmimi i shitjes', '2');
    await d.press('Ruaj');
    await d.wait(find.text('Produkt i ri'), gone: true);
    await d.wait(find.text('Prova nga kamera'));
    expect((qtyOf('Coca-Cola 1.5L'), qtyOf('Qumësht 1L'), qtyOf('Prova nga kamera')), ('3', '1', '1'));
    d.step('tri produkte me kamerë, i njëjti rritet, i panjohuri krijohet');

    await newSupplier();
    await d.wait(find.text('Personi kontaktues'));
    await d.press('Anulo');
    await d.wait(find.text('Personi kontaktues'), gone: true);
    expect(chosen(), '');
    await wire.cut();
    await newSupplier();
    await d.type('Emri', 'Depo e re');
    await d.press('Ruaj');
    await d.said('vetëm me lidhje');
    await wire.plug();
    await session.tick();
    await d.press('Ruaj');
    await d.wait(find.text('Personi kontaktues'), gone: true);
    final id = (await rows('/supply/suppliers')).firstWhere((s) => s.s('name') == 'Depo e re').s('id');
    expect(chosen(), id);
    expect(qtyOf('Coca-Cola 1.5L'), '3', reason: 'pranimi nuk humbi');
    d.step('distributori i ri nga lista: anulimi, pa internet, ruajtja');
    await d.shot('pranimi-gati');

    for (final (n, c) in [('Coca-Cola 1.5L', '1,25'), ('Qumësht 1L', '0,92'), ('Prova nga kamera', '1,10')]) {
      await d.type('Çmimi i blerjes: $n', c);
    }
    await d.press(t.widget<Btn>(find.byWidgetPredicate((w) => w is Btn && w.label.startsWith('Prano, '))).label);
    await d.said('Malli u fut në stok');
    expect(await stock('Coca-Cola 1.5L'), cola + 3);
    expect(await stock('Prova nga kamera'), 1);
    d.step('stoku pas pranimit');

    await d.tab('Porositë');
    await d.press('Porosi e re');
    await newSupplier();
    await d.type('Emri', 'depo e re');
    await d.press('Ruaj');
    await d.said('Ekziston tashmë');
    await d.press('Po, vazhdo');
    await d.wait(find.text('Personi kontaktues'), gone: true);
    expect(chosen(), isNot(anyOf('', id)));
    await camera();
    await see('5449000000439');
    await d.press('Përfundo skanimin');
    await d.press('Ruaj porosinë');
    await d.said('Porosia u ruajt');
    d.step('porosia me distributor të ri dhe kamerë');

    await d.go('stock');
    await d.tab('Inventarizimi');
    await camera();
    await see('3830001000028');
    await d.press('Përfundo skanimin');
    await d.wait(find.text('Kos 500g'));
    d.step('inventari me kamerë');
    expect(supplyTab, isNull);
  });
}

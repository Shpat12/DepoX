// Pamjet e manualit dhe të dokumenteve për ATK-në: një ditë pune, e fotografuar hap pas hapi në cilësi të lartë.
// Niset me FISCAL_APP_ID, FISCAL_LIVE_URL te ATK-ja e rreme, dhe SHOTS te dosja ku dalin.
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/lock.dart';
import 'package:marketetos/main.dart' as app;
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'drive.dart';
import 'sef_test.dart' show Atk, Printer;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('manuali', (t) async {
    final d = Drive(t), wire = Wire(), atk = Atk(), paper = Printer();
    await atk.open();
    await paper.open();
    await wire.plug();

    Future<void> write(ui.Image i, String name) async => File('$shots/m-$name.png').writeAsBytesSync((await i.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());

    /// Ekrani, ose vetëm pjesa rreth [f]; pa njoftimet që kalojnë.
    Future<void> shot(String name, [Finder? f, double pad = 0]) async {
      clearToasts();
      FocusManager.instance.primaryFocus?.unfocus();
      await d.tick(500);
      final view = t.binding.renderViews.first, all = Offset.zero & view.size, r = f == null ? all : t.getRect(f.last).inflate(pad).intersect(all);
      // ignore: invalid_use_of_protected_member
      await write(await (view.debugLayer! as OffsetLayer).toImage(r, pixelRatio: 2), name);
    }

    /// Një pjesë më e gjatë se ekrani: vizatohet e tëra nga faqja që rrëshqet.
    Future<void> whole(String name, Finder f, {double from = 0, double? height}) async {
      clearToasts();
      FocusManager.instance.primaryFocus?.unfocus();
      await d.tick(500);
      final box = t.renderObject<RenderBox>(f.last), page = t.element(f.last).findAncestorRenderObjectOfType<RenderRepaintBoundary>()!;
      final at = box.localToGlobal(Offset.zero, ancestor: page);
      // ignore: invalid_use_of_protected_member
      await write(await (page.layer! as OffsetLayer).toImage(Rect.fromLTWH(at.dx, at.dy + from, box.size.width, min(height ?? 9999, box.size.height - from)), pixelRatio: 2), name);
    }

    Finder panel(String title) => find.byWidgetPredicate((w) => w is Panel && w.title == title);
    Finder inside(String title, String button) => find.descendant(of: panel(title), matching: find.widgetWithText(Btn, button));
    final dialog = find.byWidgetPredicate((w) => w is Dialog);
    Finder card() => find.descendant(of: dialog.last, matching: find.byType(Material)).first;
    const coca = '5449000000439', milk = '3830001000011';
    Future<void> pay(String button) async {
      await d.press('Cash');
      await d.press(button);
      await d.wait(find.byType(Dialog), gone: true);
      await d.tick(900);
    }

    const print = 'Përfundo + fatura (Enter)';

    /* ── Lidhja dhe kyçja ── */
    await app.boot('${(await getTemporaryDirectory()).path}/manuali-${DateTime.now().millisecondsSinceEpoch}.db');
    await t.pumpWidget(const app.MarketetOS());
    await d.tick(1200);
    await shot('01-serveri');
    await d.type('Adresa e serverit', '127.0.0.1:${wire.port}');
    await d.press('Vazhdo');
    await d.wait(find.text('Kyçuni'));
    await shot('02-kycja');
    await d.login('pronari', 'demo1234');
    await d.ready();
    local
      ..set('printMode', 'net')
      ..set('printerIp', '127.0.0.1:${paper.port}');
    await d.go('pos');
    await d.tap(find.byTooltip('Më vonë'));

    /* ── Përgatitja ── */
    await d.go('settings');
    await d.type('Nr. fiskal (NUI)', '810000000');
    await whole('03-biznesi', panel('Biznesi'), height: 560);
    await d.tap(inside('Biznesi', 'Ruaj'));
    await d.said('Cilësimet u ruajtën.');
    await d.choose('Gjendja', 'I vërtetë, te ATK-ja');
    await d.type('Emri zyrtar i tatimpaguesit', 'Market Demo SH.P.K.');
    await d.type('Numri i TVSH-së', '330000000');
    await d.type('Numri i fiskalizimit', 'F-000001');
    await d.type('Numri i njësisë: ${session.store.s('name')}', '5130484');
    await d.type('Qyteti: ${session.store.s('name')}', 'Prishtinë');
    await d.tap(inside('Kuponi fiskal (Kosovë)', 'Ruaj'));
    await d.said('Cilësimet u ruajtën.');
    await d.wait(find.text('Regjistro këtë pajisje'));
    await whole('04-fiskal', panel('Kuponi fiskal (Kosovë)'));
    await d.go('pos');
    await d.scan(coca);
    await d.wait(find.textContaining('prandaj nuk mund të shesë'));
    await shot('05-paregjistruar');
    await d.go('settings');
    await d.press('Regjistro këtë pajisje');
    await d.type('Numri i arkës (Pos ID)', '1');
    await shot('06-regjistrimi', card());
    await d.press('Regjistro');
    await d.see(find.text('Kjo pajisje'));
    await d.go('home');
    local.set('printerIp', '192.168.1.50');
    await d.go('settings');
    await d.tick(400);
    await whole('07-printeri', panel('Printeri i faturave'));
    local.set('printerIp', '127.0.0.1:${paper.port}');
    await d.go('products');
    await d.press('Kategoritë');
    await shot('08-kategorite', card());
    await d.shut();

    /* ── Shitja ── */
    await d.go('pos');
    await d.tick(600);
    await d.scan(milk);
    await d.scan(milk);
    await d.tap(find.text('Banane'));
    await d.type('Sasia (kg)', '0,75');
    await d.press('Shto në shportë');
    await shot('09-shporta');
    await d.press('Cash');
    await d.type('Klienti dha', '10');
    await shot('10-cash', card());
    await d.press(print);
    await d.wait(find.text('Kuponi u pranua nga ATK-ja'));
    await shot('11-u-pranua');
    await d.press('Shfaq kuponin me QR');
    await d.tick(500);
    await shot('12-kuponi', card());
    await d.shut();
    await d.scan(coca);
    await d.press('Kartelë');
    await shot('13-kartela', card());
    await d.press('U pagua + fatura (Enter)');
    await d.wait(find.byType(Dialog), gone: true);
    await d.tick(900);
    if (find.text('Me borxh').evaluate().isNotEmpty) {
      await d.scan(milk);
      await d.press('Me borxh');
      await d.tap(find.descendant(of: dialog, matching: find.byType(ListTile)).first);
      await shot('14-borxhi', card());
      await d.press(print);
      await d.wait(find.byType(Dialog), gone: true);
      await d.tick(900);
    }

    /* ── Pa lidhje dhe i refuzuar ── */
    atk.wait = 9000;
    await d.scan(milk);
    await pay(print);
    await d.wait(find.text('Kuponi: OFFLINE, dërgohet vetë'), s: 12);
    await shot('15-offline');
    atk.wait = 0;
    await d.wait(find.textContaining('OFFLINE. Kuponët ruhen'), gone: true, s: 60);
    atk.status = 400;
    await d.scan(coca);
    await pay(print);
    await d.wait(find.text('Provo përsëri'));
    await shot('16-refuzimi');
    await d.press('Shiko');
    await d.wait(find.text('Kupon i ri'));
    await shot('17-te-refuzuarit', card());
    atk.status = 200;
    await d.press('Kupon i ri');
    await d.wait(find.textContaining('Asnjë. Të gjithë'));
    await d.shut();

    /* ── Kthimi, anulimi, blloku ── */
    await d.scan(milk);
    await d.scan(coca);
    await pay(print);
    await d.go('sales');
    await d.tick(700);
    await shot('18-shitjet');
    Future<J> last() async => J.of(await api.call('/sales')).l('rows').first;
    await d.tap(find.text('#${(await last()).i('number')}'));
    await d.tick(700);
    await shot('19-shitja', card());
    await d.press('Kthim malli');
    await d.press('Krejt');
    await d.type('Arsyeja', 'I prishur');
    await shot('20-kthimi', card());
    await d.tap(find.byWidgetPredicate((w) => w is Btn && w.label.startsWith('Kthe ')));
    await d.said('Kthimi u regjistrua');
    await d.tick(1200);
    await d.shut();
    await d.go('pos');
    await d.scan(coca);
    await pay(print);
    await d.go('sales');
    await d.tap(find.text('#${(await last()).i('number')}'));
    await d.press('Anulo shitjen');
    await d.type('Arsyeja', 'Gabim në pagesë');
    await shot('21-anulimi', card());
    await d.tap(find.widgetWithText(Btn, 'Anulo shitjen').last);
    await d.wait(find.text('Printo anulimin'));
    await d.shut();
    await d.go('pos');
    await d.go('sales');
    await d.press('Kupon nga blloku i letrës');
    await d.type('Numri i kuponit në bllok', '000145');
    await d.type('Ora', '0:01');
    await d.type('Shto artikullin', 'qumësht');
    await d.tap(find.descendant(of: find.byType(ListTile), matching: find.textContaining('Qumësht')));
    await d.type('Shto artikullin', '');
    await shot('22-blloku', card());
    await d.tap(find.byWidgetPredicate((w) => w is Btn && w.label.startsWith('Regjistro ')));
    await d.said('Kuponi i bllokut u regjistrua.');

    /* ── Pa internet ── */
    await d.go('pos');
    await wire.cut();
    await d.scan(milk);
    await pay(print);
    await d.wait(find.textContaining('Presin 1.'));
    await shot('23-pa-internet');
    await wire.plug();
    await d.until(() => api.online.value && !offline.waiting(session.businessId), 'Radha nuk u dërgua', s: 40);

    /* ── Mbyllja, punëtorët, historia, eksporti, siguria ── */
    await d.go('shifts');
    await d.tick(700);
    await shot('24-mbylljet');
    await d.go('staff');
    await d.tick(700);
    await shot('25-punetoret');
    await d.tap(find.text('arketari'));
    await d.tick(600);
    await shot('26-punetori', card());
    await d.shut();
    lock.set('4826', 5);
    await d.go('settings');
    await d.tick(400);
    await whole('27-pini', panel('PIN-i im në këtë pajisje'));
    await whole('28-siguria', panel('Siguria e të dhënave'));
    await whole('29-fiskal-gati', panel('Kuponi fiskal (Kosovë)'), from: max(0, t.getSize(panel('Kuponi fiskal (Kosovë)')).height - 442));
    await d.press('Nxirr të dhënat');
    await shot('30-eksporti', card());
    await d.press('Anulo');
    lock.now();
    await d.tick(700);
    await shot('31-ekrani-i-kycur');
    lock.unlock('4826');
    await d.tick(400);
    await d.go('audit');
    await d.tick(900);
    await shot('32-historia');
    await d.press('Kontrollo historinë');
    await d.wait(find.textContaining('të gjithë në rregull'));
    await shot('33-kontrolli', card());
    await d.shut();
    await d.go('reports');
    await d.tick(1200);
    await shot('34-raportet');
    await d.go('home');
    await d.tick(1200);
    await shot('35-kryefaqja');
    await d.go('pos');
    await d.press('Mbyll arkën');
    await d.type('Sa para ka realisht në sirtar?', '150');
    await shot('36-mbyllja', card());
    await d.tap(find.widgetWithText(Btn, 'Mbyll arkën').last);
    await d.wait(find.text('Printo raportin'));
    await shot('37-raporti-i-arkes', card());
    await d.press('Mbaro');
    await d.wait(find.text('Hap arkën'));
    await shot('38-hapja');
    d.step('pamjet e manualit');
  }, timeout: const Timeout(Duration(minutes: 9)));
}

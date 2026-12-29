// 1.9.0, pjesa e dytë: gjithçka rreth faturave që fatura_test nuk e klikon. Paralajmërimet për cash, email-i, vonesat, muaji i kaluar, fshirja, lista e stokut.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/dates.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/files.dart';
import 'package:marketetos/main.dart' show printer;
import 'package:marketetos/pages/edi.dart' show stockClock;
import 'package:marketetos/pages/pos.dart' show newId;
import 'package:marketetos/shell.dart' as shell;
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart';

import 'drive.dart';

/// Shërbim email-i i rremë: e pranon letrën dhe e ruan siç erdhi.
class Mail {
  final got = <String>[];
  late ServerSocket s;
  Future<int> open() async {
    s = await ServerSocket.bind('127.0.0.1', 0);
    s.listen((c) {
      var data = false, text = StringBuffer();
      c.write('220 prova\r\n');
      c.cast<List<int>>().transform(latin1.decoder).transform(const LineSplitter()).listen((l) {
        if (data) {
          if (l == '.') {
            data = false;
            got.add('$text');
            text = StringBuffer();
            c.write('250 ok\r\n');
          } else {
            text.writeln(l);
          }
        } else if (l.toUpperCase().startsWith('DATA')) {
          data = true;
          c.write('354 shkruaj\r\n');
        } else if (l.toUpperCase().startsWith('QUIT')) {
          c.write('221 mirupafshim\r\n');
        } else {
          c.write('250 ok\r\n');
        }
      }, onError: (_) {});
    });
    return s.port;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('bizneset', (t) async {
    final d = Drive(t), mail = Mail(), saved = <String, Uint8List>{}, printed = <String>[], year = DateTime.now().year;
    saveDoc = (n, b) async => saved[n] = b;
    Future<List<J>> rows(String path) async => J.list(await api.call(path));
    Future<J> firm(String name) async => J.of(await api.call('/customers/${(await rows('/customers')).firstWhere((c) => c.s('name') == name).s('id')}'));
    Finder panel(String title) => find.byWidgetPredicate((w) => w is Panel && w.title == title);
    Finder within(Finder a, Finder f) => find.descendant(of: a, matching: f);
    bool phone() => find.textContaining('Shporta (').evaluate().isNotEmpty;
    Future<void> basket() async {
      if (phone()) await d.tap(find.textContaining('Shporta ('));
    }

    Future<void> closeBasket() async {
      if (find.byTooltip('Mbyll shportën').evaluate().isNotEmpty) await d.tap(find.byTooltip('Mbyll shportën'));
    }

    final port = await mail.open();
    await d.start(server, 'bizneset');
    printer.direct = (p, layout, name) {
      printed.add(name);
      return true;
    };
    printer.printers = () async => [const Printer(url: 'a4', name: 'A4')];

    /* ── Super Admin-i lidh email-in ── */
    await d.admin('prove-1234');
    await api.call('/admin/mail', method: 'PUT', body: {'host': '127.0.0.1', 'port': port, 'security': 'none', 'username': '', 'secret': '', 'sender': 'marketi@prova.test', 'password': 'prove-1234'});
    await d.tap(find.byTooltip('Dil'));
    await d.login('pronari', 'demo1234');
    await d.ready();
    await api.call('/settings/business', method: 'PUT', body: {'name': 'Market Demo', 'taxNumber': '810000000', 'phone': '044', 'address': 'Rr. A 1', 'vatRegistered': true, 'defaultVat': 18, 'receiptFooter': 'F', 'expiryAlertDays': 14});
    await api.call('/settings/invoice', method: 'PUT', body: {'legalName': 'Market Demo SH.P.K.', 'vatNumber': '330000000', 'bankName': 'Banka', 'bankAccount': '123'});
    await session.refresh();

    /* ── Shitje të vjetra pa internet: një faturë në vonesë, dy muaj që presin ── */
    final store = session.store.s('id'), cat = J.of(await api.call('/pos/catalog?storeId=$store')), milk = cat.l('products').firstWhere((p) => p.s('name') == 'Qumësht 1L');
    var reg = cat.l('registers').first;
    if (!reg.has('shiftId')) {
      await api.call('/shifts/open', body: {'id': newId(), 'registerId': reg.s('id'), 'openingFloat': 0});
      reg = J.of(await api.call('/pos/catalog?storeId=$store')).l('registers').first;
    }
    Future<String> buyer(String name, String nui) async => (J.of(await api.call('/pos/buyers', body: {'id': newId(), 'name': name, 'taxNumber': nui, 'address': 'Rr. B'}))).s('id');
    final late = await buyer('Vonë SH.P.K.', '811111111'), a = await buyer('Muaji A', '812222222'), b = await buyer('Muaji B', '813333333');
    await buyer('Pa blerje', '814444444');
    final n = DateTime.now(), lastMonth = DateTime(n.year, n.month - 1, 10, 12);
    Future<void> old(String customer, String doc, DateTime at) => api.call('/sales', body: {
          'id': newId(), 'registerId': reg.s('id'), 'shiftId': reg.s('shiftId'), 'customerId': customer, 'doc': doc, 'offline': true, 'soldAt': at.toUtc().toIso8601String(),
          'items': [{'productId': milk.s('id'), 'qty': 10, 'unitPrice': 1.19}], 'payments': [{'method': 'credit', 'amount': 11.9}],
        });
    await old(late, 'invoice', n.subtract(const Duration(days: 40)));
    for (final c in [a, b]) {
      await old(c, 'monthly', lastMonth);
    }

    /* ── Kryefaqja ── */
    stockClock = () => DateTime(year + 1, 1, 3);
    await d.go('settings');
    await d.go('home');
    await d.wait(find.textContaining('Vonë SH.P.K. nuk ka paguar 11,90 €'));
    await d.wait(find.text('2 fatura duhen lëshuar'));
    await d.wait(find.text('Lista e stokut më 31.12.$year'));
    await d.shot('b01-kryefaqja');
    await d.press('Shkarko');
    // Data e ardhshme (viti ende nuk ka mbaruar) refuzohet; dita e sotme jo.
    await d.wait(find.text('Lista e stokut'));
    await d.press('Ruaj Excel');
    if (DateTime.now().month != 12 || DateTime.now().day != 31) {
      await d.said('Zgjidhni një ditë që ka kaluar');
      await d.press('Anulo');
    }
    stockClock = DateTime.now;
    d.step('kryefaqja: vonesa, faturat që presin, lista e stokut');

    /* ── Faturat e muajit, të gjitha me një klikim ── */
    final row = find.ancestor(of: find.text('2 fatura duhen lëshuar'), matching: find.byType(Row)).first;
    await d.tap(within(row, find.widgetWithText(Btn, 'Lësho')));
    await d.wait(find.text('Presin faturën'));
    expect(shell.page.value, 'customers');
    await d.shot('b02-presin');
    await d.press('Lësho të gjitha (2)');
    await d.said('U lëshuan 2 fatura');
    await d.wait(find.text('Asnjë biznes nuk pret faturë.'));
    await d.shut();
    expect(((await firm('Muaji A')).l('invoices').single.n('total'), (await firm('Muaji B')).l('waiting').length), (11.9, 0));
    d.step('«Lësho të gjitha»');

    /* ── Vonesa te lista, email-i ── */
    await d.go('home');
    await d.see(find.textContaining('Vonë SH.P.K. nuk ka paguar'));
    await d.tap(within(find.ancestor(of: find.textContaining('Vonë SH.P.K. nuk ka paguar'), matching: find.byType(Row)).first, find.widgetWithText(Btn, 'Shiko')));
    await d.wait(find.textContaining('Vonë 2')); // 40 − 15 = 25 ditë
    await d.shot('b03-vone');
    await d.press('Ndrysho të dhënat');
    await d.type('Email', 'jo-email');
    await d.press('Ruaj');
    await d.said('Adresa e email-it nuk është e saktë');
    await d.type('Email', 'kafe@bora.test');
    await d.type('NUI / Nr. fiskal', '812222222');
    await d.press('Ruaj');
    await d.said('e ka tashmë këtë NUI');
    await d.type('NUI / Nr. fiskal', '811111111');
    await d.press('Ruaj');
    await d.said('U ruajt.');
    await d.tap(find.textContaining('$year-0000').first);
    await d.press('Dërgo me email');
    await d.said('U dërgua te kafe@bora.test');
    final letter = mail.got.last;
    expect(letter, allOf(contains('To: kafe@bora.test'), contains('application/pdf'), contains('JVBERi'))); // «%PDF» në Base64
    await d.shot('b04-email');
    // Pa printer A4 të zgjedhur thuhet; me të printon.
    await d.press('Printo A4');
    await d.said('Zgjidhni printerin A4');
    local.set('a4Printer', 'a4');
    await d.press('Printo A4');
    await d.until(() => printed.isNotEmpty, 'Fatura nuk u printua');
    await d.shut();
    await d.shut();
    d.step('fatura në vonesë, email-i me PDF, gabimet te të dhënat');

    /* ── Fshirja ── */
    await d.go('customers');
    await d.tab('Bizneset');
    await d.shot('b05-lista');
    Future<void> remove(String name) async {
      await d.type('Emri, NUI ose telefoni', name);
      await d.tap(find.text(name).hitTestable().last);
      await d.press('Ndrysho të dhënat');
      await d.press('Fshi');
      await d.tap(d.button('Fshi').last);
    }

    await remove('Vonë SH.P.K.');
    await d.said('Klienti ka borxh të hapur');
    await d.press('Anulo');
    await d.shut();
    await d.shut();
    await remove('Pa blerje');
    await d.until(() => find.widgetWithText(Btn, 'Ndrysho të dhënat').evaluate().isEmpty || find.byType(Dialog).evaluate().length <= 1, 'Biznesi nuk u fshi');
    while (find.byType(Dialog).evaluate().isNotEmpty) {
      await d.shut();
    }
    expect((await rows('/customers')).any((c) => c.s('name') == 'Pa blerje'), isFalse);
    // Kërkimi me NUI.
    await d.type('Emri, NUI ose telefoni', '8122');
    await d.wait(find.text('Muaji A'));
    await d.wait(find.text('Muaji B'), gone: true);
    d.step('fshirja: me borxh jo, pa borxh po; kërkimi me NUI');

    /* ── Pagesa më vonë me afat, profatura nga kartela ── */
    await d.go('pos');
    await d.tick(1500);
    await d.scan('5*3830001000011');
    await basket();
    await d.press('Faturë për biznes');
    await d.type('Kërko me emër ose NUI', 'muaji a');
    await d.tap(find.text('Muaji A'));
    await d.press('Më vonë');
    await d.choose('Paguhet brenda', '30 ditësh, deri më ${fmtDate(today(30))}');
    await d.shot('b06-afati');
    await d.press('Vetëm lësho');
    await d.said('Fatura $year-');
    await closeBasket();
    expect((await firm('Muaji A')).l('invoices').first.s('dueDate'), today(30));
    Future<void> proforma(String what) async {
      await d.scan(what);
      await basket();
      await d.press('Faturë për biznes');
      await d.type('Kërko me emër ose NUI', 'muaji a');
      await d.tap(find.text('Muaji A'));
      await d.press('Profaturë');
      await d.press('Vetëm ruaj');
      await d.wait(find.text('PROFATURË'));
      await d.shut();
      await closeBasket();
    }

    await proforma('2*3830001000011');
    await proforma('3*3830001000011');
    Future<void> card(String number) async {
      await d.go('customers');
      await d.tab('Bizneset');
      await d.type('Emri, NUI ose telefoni', 'muaji a');
      await d.tap(find.text('Muaji A').hitTestable().last);
      await d.tab('Profaturat (2)');
      await d.tap(find.text(number));
    }

    await card('P-$year-00001');
    await d.press('Anulo profaturën');
    await d.tap(d.button('Anulo profaturën').last);
    await d.wait(find.text('Anuluar'));
    await d.shut();
    await card('P-$year-00002');
    await d.shot('b07-profatura');
    await d.press('Bëje faturë në arkë');
    await d.until(() => shell.page.value == 'pos', 'Arka nuk u hap');
    await d.wait(find.textContaining('3,57 €'));
    await basket();
    await d.press('Faturë për biznes');
    await d.wait(find.text('Si paguan?'));
    await d.press('Kartelë');
    await d.press('Lësho dhe printo');
    await d.said('Fatura $year-');
    await closeBasket();
    expect((await firm('Muaji A')).l('proformas').where((p) => p.has('saleId')).length, 1);
    d.step('pagesa me afat; profatura anulohet dhe bëhet faturë nga kartela');

    /* ── Paratë me cash: distributori dhe rroga ── */
    final sup = (await rows('/supply/suppliers')).firstWhere((s) => s.s('name') == 'Distributori Qendror');
    await api.call('/supply/purchases', body: {'id': newId(), 'storeId': store, 'supplierId': sup.s('id'), 'invoiceNumber': 'F-900', 'items': [{'productId': milk.s('id'), 'qty': 500, 'unitCost': 0.92}]});
    await d.go('supply');
    await d.tab('Distributorët dhe borxhet');
    await d.tap(find.text('Distributori Qendror'));
    await d.see(find.text('F-900'));
    await d.tap(find.widgetWithText(Btn, 'Paguaj').first);
    await d.type('Shuma', '350');
    await d.press('Regjistro pagesën');
    await d.said('Po e paguani me cash');
    await d.shot('b08-distributori');
    await d.press('Anulo');
    await d.choose('Mënyra', 'Bankë');
    await d.press('Regjistro pagesën');
    await d.said('Pagesa u regjistrua');
    await d.shut();
    // I njëjti paralajmërim kur malli paguhet me cash sapo pranohet.
    await d.press('Prano mall');
    await d.choose('Distributori', 'Distributori Qendror');
    await d.search('oriz');
    await d.type('Sasia: Oriz 1kg', '300');
    await d.type('Paguhet tani', '400');
    await d.tap(find.byWidgetPredicate((w) => w is Btn && w.label.startsWith('Prano, ')));
    await d.said('dhe po e paguani me cash');
    await d.press('Anulo');
    await d.type('Paguhet tani', '0');
    await d.tap(find.byWidgetPredicate((w) => w is Btn && w.label.startsWith('Prano, ')));
    await d.said('Malli u fut në stok');
    await d.go('staff');
    await d.tab('Orët dhe rrogat');
    await d.tap(find.text('Arta Krasniqi').hitTestable().last);
    await d.press('Jep paradhënie');
    await d.type('Shuma', '20');
    await d.press('Regjistro');
    await d.said('përmes bankës');
    await d.shot('b09-rroga');
    await d.press('Po, vazhdo');
    await d.said('Pagesa u regjistrua te shpenzimet');
    await d.shut();
    d.step('cash mbi 300 € te distributori dhe rroga: pyetet, dhe vendos pronari');

    /* ── Kutia dhe cilësimet ── */
    for (final (text, shown) in [('biznes i ri', 'Emri i biznesit'), ('faturat e muajit', 'Asnjë biznes nuk pret faturë.'), ('lista e stokut', 'Malli në fund të ditës')]) {
      await d.go('home');
      await d.tick(600);
      await d.tap(find.byTooltip('Kërko ose pyet').evaluate().isNotEmpty ? find.byTooltip('Kërko ose pyet') : find.text('Kërko ose pyet'));
      await d.tick(400);
      await t.enterText(find.byType(TextField).hitTestable().last, text);
      await d.tick(700);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await d.wait(find.text(shown));
      while (find.byType(Dialog).evaluate().isNotEmpty) {
        await d.shut();
      }
    }
    await d.go('settings');
    await d.see(panel('Fatura tatimore'));
    await d.see(find.text('Printeri A4 për faturat e bizneseve'));
    await d.type('Neni i ligjit për mallin me TVSH 0%', 'Neni 27, ligji 05/L-037');
    await d.tap(within(panel('Fatura tatimore'), find.widgetWithText(Btn, 'Ruaj')));
    await d.until(() => session.business.s('vatExemptNote').startsWith('Neni 27'), 'Neni nuk u ruajt');
    d.step('kutia dhe cilësimet');
  }, timeout: const Timeout(Duration(minutes: 9)));
}

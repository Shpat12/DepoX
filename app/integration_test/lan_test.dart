// Dy pajisje në rrjetin e marketit, pa server: aplikacioni i vërtetë dhe një pajisje e dytë (arka e një arkëtari tjetër).

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/api.dart' show Api;
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/lan.dart';
import 'package:marketetos/core/local.dart';
import 'package:marketetos/core/money.dart';
import 'package:marketetos/core/offline.dart';
import 'package:marketetos/core/session.dart';

import 'drive.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('rrjeti lokal', (t) async {
    final d = Drive(t), wire = Wire(), other = Wire();
    Future<List<J>> rows(String path) async => J.list(await api.call(path));
    bool phone() => find.textContaining('Shporta (').evaluate().isNotEmpty;
    J mine(String n) => J.of(local.catalog(session.store.s('id'))).l('products').firstWhere((p) => p.s('name') == n);

    await wire.plug();
    await d.start('127.0.0.1:${wire.port}', 'rrjeti');
    await d.login('pronari', 'demo1234');
    await d.said('Mirë se erdhe');
    await d.ready();
    await lan.hello();
    final store = session.store.s('id'), business = session.businessId;

    /* ── Pajisja e dytë ── */
    await other.plug();
    final l2 = await Local.open(':memory:');
    l2.set('server', 'http://127.0.0.1:${other.port}');
    final a2 = Api(l2), o2 = Offline(l2, a2), n2 = Lan(l2, a2, o2);
    a2.setToken(J.of(await a2.call('/auth/login', body: {'username': 'arketari', 'password': 'demo1234'})).s('token'));
    final me2 = J.of(await a2.call('/auth/me'));
    a2.user = me2.s('id');
    Future<void> fetch() async => l2.setCatalog(store, await a2.call('/pos/catalog?storeId=$store') as Map, fresh: true);
    await fetch();
    await a2.call('/devices/${l2.vault.id}', method: 'PUT', body: {'name': 'Arka e dytë', 'secret': l2.vault.secret});
    await n2.start(business);
    await n2.hello();
    n2.manual = ['127.0.0.1:${lan.port}'];
    J theirs(String n) => J.of(l2.catalog(store)).l('products').firstWhere((p) => p.s('name') == n);
    await d.until(() => lan.near.length == 1 && n2.near.length == 1, 'pajisjet nuk u gjetën', s: 20);
    d.step('pajisjet gjejnë njëra-tjetrën');

    /* ── Bie serveri ── */
    await wire.cut();
    await other.cut();
    await api.call('/info').then((_) {}, onError: (_) {});
    a2.online.value = false;
    await d.wait(find.text('Rrjeti lokal, 2 pajisje'));
    await d.go('pos');
    final cola = mine('Coca-Cola 1.5L').n('qty'), reg = J.of(l2.catalog(store)).l('registers').firstWhere((r) => r.has('shiftId')), c = theirs('Coca-Cola 1.5L');
    // Shitja e arkës së dytë; stokun e vet e zbret faqja e saj, si te aplikacioni.
    Future<void> sell2(J p, double q) async {
      await o2.sell({
        'id': newKey(), 'registerId': reg.s('id'), 'shiftId': reg.s('shiftId'), 'soldBy': a2.user, 'soldAt': DateTime.now().toUtc().toIso8601String(), 'items': [{'productId': p.s('id'), 'qty': q, 'unitPrice': p.n('salePrice'), 'discount': 0}], 'payments': [{'method': 'cash', 'amount': round3(p.n('salePrice') * q)}],
      }, businessId: business, userId: a2.user, userName: 'Arta', total: p.n('salePrice') * q, clearCart: () {}, restoreCart: () {});
      l2.setCatalog(store, over('/pos/catalog?storeId=$store', l2.catalog(store), [{'s': {store: {p.s('id'): -q}}}])!);
    }

    await sell2(c, 90);
    await d.until(() => mine('Coca-Cola 1.5L').n('qty') == cola - 90, 'stoku këtu: ${mine('Coca-Cola 1.5L').n('qty')}');
    // Në ekran: tani mbeten 6, dhe arka paralajmëron për 7.
    await d.scan('7*5449000000439');
    if (phone()) await d.tap(find.textContaining('Shporta ('));
    await d.press('Cash');
    await d.said('në stok ka vetëm 6 copë');
    await d.shot('rrjeti-stoku');
    await d.press('Po, vazhdo');
    await d.press('Përfundo (Enter)');
    await d.said('U ruajt në pajisje');
    await d.until(() => l2.catalog(store) != null && theirs('Coca-Cola 1.5L').n('qty') == cola - 97, 'stoku atje: ${theirs('Coca-Cola 1.5L').n('qty')}');
    d.step('stoku i përbashkët në të dy arkat, me paralajmërim');

    /* ── Çmimi, produkti dhe klienti i ri pa server ── */
    await d.go('products');
    await d.tap(find.text('Kos 500g'));
    await d.type('Çmimi i shitjes', '0,95');
    await d.type('Emri', 'Kos tjetër');
    await d.press('Ruaj');
    await d.said('vetëm çmimi i shitjes');
    await d.type('Emri', 'Kos 500g');
    await d.press('Ruaj');
    await d.said('Çmimi u ndryshua');
    await d.until(() => theirs('Kos 500g').n('salePrice') == .95, 'çmimi i ri nuk arriti');
    await d.go('home');
    await d.go('products');
    await d.press('Produkt i ri');
    await d.type('Emri', 'Produkt pa server');
    await d.type('Barkodi', '8690000000012');
    await d.type('Çmimi i shitjes', '3');
    await d.type('Stoku fillestar', '9');
    await d.press('Ruaj');
    await d.said('Produkti u shtua');
    await d.until(() => J.of(l2.catalog(store)).l('products').any((p) => p.s('name') == 'Produkt pa server' && p.n('qty') == 9), 'produkti i ri nuk arriti');
    await d.wait(find.text('Produkt pa server'));
    final fresh = theirs('Produkt pa server');
    await d.go('customers');
    await d.press('Klient i ri');
    await d.type('Emri', 'Klient pa server');
    await d.press('Ruaj');
    await d.until(() => J.of(l2.catalog(store)).l('customers').any((x) => x.s('name') == 'Klient pa server'), 'klienti i ri nuk arriti');
    d.step('produkti dhe klienti i ri shihen te arka tjetër');

    // Arka e dytë shet produktin që serveri ende nuk e njeh.
    await sell2(fresh, 2);
    await d.go('settings');
    await d.see(find.text('Rrjeti lokal'));
    await d.see(find.textContaining('veprime të arkës pa dërguar'));
    await d.shot('rrjeti-cilesimet');

    /* ── Kthehet serveri, së pari vetëm te arka e dytë ── */
    await other.plug();
    a2.online.value = true;
    await o2.sync(business);
    expect(o2.of(business).single.error, isNull, reason: 'shitja e produktit të ri pret krijimin e tij');
    await wire.plug();
    await session.tick();
    await d.until(() => offline.of(business).isEmpty, 'radha: ${[for (final i in offline.of(business)) '${i.title} ${i.error}']}', s: 30);
    await d.until(() => n2.stranded().isEmpty, 'arka e dytë nuk e mori vesh', s: 20);
    await o2.sync(business);
    expect(o2.of(business), isEmpty);
    await fetch();
    final now = await rows('/products?storeId=$store');
    double qty(String n) => now.firstWhere((p) => p.s('name') == n).n('qty');
    expect((qty('Coca-Cola 1.5L'), qty('Produkt pa server')), (cola - 97, 7));
    expect((theirs('Coca-Cola 1.5L').n('qty'), theirs('Produkt pa server').n('qty')), (cola - 97, 7));
    expect(now.firstWhere((p) => p.s('name') == 'Kos 500g').n('salePrice'), .95);
    expect((await rows('/customers')).any((x) => x.s('name') == 'Klient pa server'), isTrue);
    await n2.stop();
    d.step('serveri: gjithçka një herë, dhe të dy arkat tregojnë të njëjtin stok');
  });
}

int _k = 0;
String newKey() => '00000000-0000-4000-8000-${(DateTime.now().millisecondsSinceEpoch * 10 + _k++).toString().substring(2).padLeft(12, '0')}';

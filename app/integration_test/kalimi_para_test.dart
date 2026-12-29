// Përditësimi pa humbje, pjesa 1: ky skedar kopjohet te një version i vjetër i aplikacionit (shih simulimi/kalimi.py). Punon me internet dhe pa të,
// lë punë të padërguar dhe një shportë të papaguar, dhe shkruan çka duhet të gjendet pas përditësimit. Përdor vetëm çka ka çdo version që nga 1.3.0.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/main.dart' as app;
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'drive.dart';

const _dir = String.fromEnvironment('DOSJA'), _port = int.fromEnvironment('PORTA');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('para', (t) async {
    final d = Drive(t), wire = Wire()..port = _port;
    String id() => const Uuid().v4();
    Future<List<J>> rows(String path) async => J.list(await api.call(path));
    await wire.plug();
    await app.boot('$_dir/m.db');
    await t.pumpWidget(const app.MarketetOS());
    await d.type('Adresa e serverit', '127.0.0.1:$_port');
    await d.press('Vazhdo');
    await d.login('pronari', 'demo1234');
    await d.wait(find.byTooltip('Dil'));
    await d.ready();
    await d.go('settings');
    await d.type('PIN-i i ri', '2580');
    await d.press('Ndiz kyçjen');
    await d.tick(500);
    local
      ..set('printMode', 'net')
      ..set('printerIp', '10.9.8.7')
      ..set('theme', 'dark');

    final store = session.store.s('id'), today = DateTime.now().toIso8601String().substring(0, 10);
    final products = await rows('/products?storeId=$store');
    J product(String n) => products.firstWhere((p) => p.s('name') == n);
    final coca = product('Coca-Cola 1.5L').s('id'), milk = product('Qumësht 1L').s('id'), oil = products.firstWhere((p) => p.s('unit') == 'copë' && p.s('id') != coca && p.s('id') != milk).s('id');
    final supplier = (await rows('/supply/suppliers')).first.s('id'), customer = (await rows('/customers')).firstWhere((c) => c.n('balance') > 5).s('id');
    final shift = (await rows('/shifts')).firstWhere((s) => !s.has('closedAt')).s('id');

    Future<void> sell(List<String> codes) async {
      for (final c in codes) {
        await d.scan(c);
      }
      await d.press('Cash');
      await d.tap(find.byWidgetPredicate((w) => w is Btn && w.label.startsWith('Përfundo') && !w.label.contains('fatura')));
      await d.wait(find.byType(Dialog), gone: true);
      await d.tick(500);
    }

    /// Një veprim i çdo lloji që pret në radhë kur nuk ka lidhje.
    Future<void> work(String how) async {
      final sold = J.of(await api.read('/sales?from=$today&to=$today').then((r) => r.data)).l('rows').where((s) => s.n('returned') == 0 && s.s('status') == 'completed').toList();
      final one = J.of(await api.read('/sales/${sold[how == 'me' ? 0 : 1].s('id')}').then((r) => r.data)), item = one.l('items').first;
      await session.act('Shpenzim $how', '/expenses', {'id': id(), 'storeId': store, 'category': 'Transporti', 'amount': 7.3, 'method': 'cash', 'spentOn': today, 'note': 'kalimi $how'});
      await session.act('Dëmtim $how', '/stock/adjust', {'storeId': store, 'productId': milk, 'type': 'waste', 'qty': 2, 'note': 'kalimi $how'});
      await session.act('Inventar $how', '/stock/inventory', {'storeId': store, 'items': [{'productId': oil, 'counted': how == 'me' ? 31 : 44}]});
      await session.act('Borxh $how', '/customers/$customer/payments', {'id': id(), 'amount': 1.25, 'method': 'bank', 'note': 'kalimi $how'});
      await session.act('Dalje $how', '/shifts/$shift/cash', {'type': 'out', 'amount': 3.4, 'note': 'kalimi $how'}, kind: 'cash');
      await session.act('Pranim $how', '/supply/purchases', {'id': id(), 'storeId': store, 'supplierId': supplier, 'invoiceNumber': 'KAL-$how', 'invoiceDate': today, 'items': [{'productId': coca, 'qty': 6, 'unitCost': 1.1, 'expiryDate': '2027-08-01'}]});
      await session.act('Kthim $how', '/sales/${one.s('id')}/return', {'id': id(), 'reason': 'kalimi $how', 'method': 'card', 'restock': true, 'items': [{'saleItemId': item.s('id'), 'qty': item.n('qty')}]});
    }

    await d.go('pos');
    await sell(['5449000000439', '3830001000011']);
    await sell(['3830001000011']);
    await d.go('home');
    await work('me');
    expect(offline.of(session.businessId), isEmpty);
    // Shitjet lexohen në pajisje, që kthimi pa internet t'i ketë.
    final list = J.of(await api.read('/sales?from=$today&to=$today').then((r) => r.data)).l('rows');
    for (final s in list.take(4)) {
      await api.read('/sales/${s.s('id')}');
    }
    d.step('puna me internet');

    await wire.cut();
    await api.call('/info').then((_) {}, onError: (_) {});
    await d.until(() => !api.online.value, 'Nuk u vu re ndërprerja', s: 40);
    await d.go('pos');
    for (var i = 0; i < 4; i++) {
      await sell([for (var k = 0; k <= i; k++) k.isEven ? '5449000000439' : '3830001000011']);
    }
    await work('pa');
    await d.scan('5449000000439');
    await d.scan('3830001000011');
    await d.scan('3830001000011');
    await d.tick(500);
    final wait = offline.of(session.businessId);
    expect(wait.length, 11);
    File('$_dir/pritet.json').writeAsStringSync(jsonEncode({
      'store': store, 'coca': coca, 'milk': milk, 'oil': oil, 'customer': customer, 'today': today,
      'cart': local.json(session.own('cart')), 'queue': [for (final q in wait) {'id': q.id, 'kind': q.kind, 'path': q.path, 'title': q.title, 'total': q.total, 'payload': q.payload, 'at': q.createdAt}],
    }));
    d.step('${wait.length} veprime pa internet dhe një shportë e papaguar; programi mbyllet me forcë');
  }, timeout: const Timeout(Duration(minutes: 6)));
}

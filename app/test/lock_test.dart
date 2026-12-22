import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/api.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/lock.dart';
import 'package:marketetos/main.dart' as app;

void main() {
  testWidgets('PIN-i: gabimet, pritja, rihapja dhe dalja', (t) async {
    await t.runAsync(() => app.boot(':memory:'));
    expect(() => lock.set('1111', 5), throwsA(isA<Fail>()));
    expect(() => lock.set('3456', 5), throwsA(isA<Fail>()));
    lock.set('2580', 5);
    expect('${local.json('pins')}', isNot(contains('2580')));
    lock.now();
    for (var i = 0; i < 4; i++) {
      expect(lock.unlock('0000'), isFalse);
      expect(lock.wait(), 0);
    }
    expect(lock.unlock('0000'), isFalse);
    expect(lock.wait(), greaterThan(50));
    expect(lock.unlock('2580'), isFalse, reason: 'edhe PIN-i i saktë pret');
    local.setJson('pins', {for (final e in (local.json('pins') as Map).entries) e.key: {...e.value as Map, 'wait': null}});
    expect(lock.unlock('2580'), isTrue);
    lock.now();
    session.onSignedOut('');
    expect(lock.locked || lock.on, isFalse);
    await t.pumpWidget(const app.MarketetOS());
    await t.pumpWidget(Container());
  }, skip: false);
}

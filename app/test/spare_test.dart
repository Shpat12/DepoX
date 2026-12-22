import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/api.dart';
import 'package:marketetos/core/local.dart';
import 'package:marketetos/core/offline.dart';
import 'package:marketetos/core/spare.dart';

void main() {
  test('veprimet e padërguara ruhen në USB, të enkriptuara, dhe kthehen në një pajisje tjetër', () async {
    final d = await Directory.systemTemp.createTemp('usb'), l = await Local.open(':memory:'), q = Offline(l, Api(l)..online.value = false), s = Spare(l, q);
    Future<void> sell(String id) => q.sell({'id': id, 'soldAt': '2026-01-01T10:00:00Z', 'x': 'SEKRET'}, businessId: 'b', userName: 'A', total: 1, clearCart: () {}, restoreCart: () {});
    await expectLater(s.setUp('offline', null), throwsA(isA<Fail>()));
    await expectLater(s.setUp('offline', '${d.path}/nuk-ka'), throwsA(isA<Fail>()));
    await sell('1');
    await s.setUp('offline', d.path);
    await sell('2');
    await s.write();
    final f = d.listSync().whereType<File>().single, bytes = f.readAsBytesSync();
    expect(latin1.decode(bytes), isNot(contains('SEKRET')));
    expect(() => Spare.unpack('queue', bytes, [Uint8List(32)]), throwsA(isA<Fail>()));
    expect(() => Spare.unpack('market', bytes, [l.vault.key]), throwsA(isA<Fail>()));
    expect(() => Spare.unpack('queue', Uint8List.fromList(utf8.encode('diçka tjetër')), [l.vault.key]), throwsA(isA<Fail>()));
    final other = await Local.open(':memory:');
    final rows = [for (final r in jsonDecode(utf8.decode(Spare.unpack('queue', bytes, [Uint8List(32), l.vault.key]))) as List) (r as Map).cast<String, Object?>()];
    expect([other.restoreQueue(rows), other.restoreQueue(rows)], [2, 0]);
    expect(Offline(other, Api(other)).of('b').map((i) => i.id), ['1', '2']);

    // USB-ja hiqet: arka vazhdon dhe paralajmëron; kur kthehet, shkruhet përsëri.
    await d.delete(recursive: true);
    await sell('3');
    await s.write();
    expect(s.problem, contains('nuk u ruajt'));
    await d.create();
    await s.write();
    expect(s.problem, isNull);
    expect(d.listSync().length, 1);
    l.db.execute('delete from queue');
    q.reload();
    await s.write();
    expect(d.listSync(), isEmpty);
    await d.delete(recursive: true);
  });

  test('kodi i kopjes: i gjatë, i shkruar me çfarëdo mënyre, vetëm i sakti e hap', () async {
    final c = Spare.newCode();
    expect(RegExp(r'^([A-Z2-9]{5}-){4}[A-Z2-9]{5}$').hasMatch(c), true);
    expect(Spare.codeKey(c), Spare.codeKey(c.toLowerCase().replaceAll('-', ' ')));
    final f = Spare.pack('market', Spare.codeKey(c), Uint8List.fromList([1, 2, 3]));
    expect(Spare.unpack('market', f, [Spare.codeKey(c)]), [1, 2, 3]);
    expect(() => Spare.unpack('market', f, [Spare.codeKey(Spare.newCode())]), throwsA(isA<Fail>()));
    final l = await Local.open(':memory:'), s = Spare(l, Offline(l, Api(l)))..setCode('b', c);
    expect([s.code('b'), l.get('copyCode:b')!.contains(c)], [c, false]);
  });
}

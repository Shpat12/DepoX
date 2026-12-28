import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/fiscal.dart';
import 'package:marketetos/core/local.dart';
import 'package:marketetos/core/vault.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory d;
  late String f;
  setUp(() async {
    d = await Directory.systemTemp.createTemp('vault');
    f = '${d.path}/m.db';
  });
  tearDown(() => d.delete(recursive: true));
  bool readable(String word) => d.listSync().whereType<File>().any((x) => latin1.decode(x.readAsBytesSync()).contains(word));
  void item(Local l, String id) => l.db.execute("insert into queue (id, business_id, user_name, kind, path, payload, created_at) values (?, 'b', 'A', 'sale', '/sales', '{\"x\":\"SEKRET\"}', '2026-01-01T10:00:00Z')", [id]);

  test('databaza nuk lexohet pa çelës dhe hapet përsëri me të', () async {
    var l = await Local.open(f);
    l.set('token', 'SEKRET-TOKEN');
    item(l, '1');
    expect(readable('SEKRET'), false);
    l.db.close();
    expect(readable('SQLite format 3'), false);
    expect(() => sqlite3.open(f).select('select * from kv'), throwsA(isA<SqliteException>()));
    l = await Local.open(f);
    expect([l.get('token'), l.locked], ['SEKRET-TOKEN', <String>[]]);
    l.db.close();
  });

  test('databaza e hapur e versionit të vjetër enkriptohet pa humbur asgjë', () async {
    final old = sqlite3.open(f);
    old.execute('''create table kv (k text primary key, v text not null); create table catalog (store_id text primary key, v text not null);
      create table queue (seq integer primary key autoincrement, id text not null unique, business_id text not null, user_name text not null, kind text not null, path text not null, payload text not null, total real, created_at text not null, error text, sending integer not null default 0);
      insert into kv values ('token', 'SEKRET-1'); pragma user_version = 1; pragma journal_mode = wal;''');
    old.execute("insert into queue (id, business_id, user_name, kind, path, payload, created_at) values ('9', 'b', 'A', 'sale', '/sales', '{}', 'x')");
    old.close();
    expect(readable('SEKRET-1'), true);
    final l = await Local.open(f);
    expect([l.get('token'), l.queueRows().single['id']], ['SEKRET-1', '9']);
    expect(readable('SEKRET-1'), false);
    l.db.close();
  });

  test('pronari e fik dhe e ndez enkriptimin', () async {
    var l = await Local.open(f);
    l.set('a', 'SEKRET');
    l.setEncrypted(false);
    expect([l.get('a'), readable('SEKRET')], ['SEKRET', true]);
    l.db.close();
    l = await Local.open(f);
    expect([l.get('a'), l.vault.encrypted], ['SEKRET', false]);
    l.setEncrypted(true);
    l.set('b', '2');
    l.db.close();
    expect(readable('SEKRET'), false);
    l = await Local.open(f);
    expect([l.get('a'), l.get('b')], ['SEKRET', '2']);
    l.db.close();
  });

  test('çelësi i humbur: pajisja hapet, dhe me çelësin nga serveri kthehen shitjet, cilësimet dhe çelësi fiskal', () async {
    var l = await Local.open(f);
    final key = l.vault.key, sign = FiscalKey.create();
    item(l, '1');
    item(l, '2');
    l.set('register:s', 'r1');
    l.set('token', 'i vjetër');
    Fiscal(l).save('r', mode: 'test', key: sign, nui: 1, branch: 1, pos: 1, app: 1, city: 'X', serial: 7, at: DateTime(2026));
    l.db.close();
    File('$f.celes').deleteSync();

    l = await Local.open(f);
    expect(l.get('token'), isNull);
    expect(l.locked.length, 1);
    item(l, '2'); // e njëjta shitje nuk dyfishohet
    expect(l.recover(l.locked.single, [Uint8List(32)]), isNull);
    expect(l.locked.length, 1);
    expect(l.recover(l.locked.single, [Uint8List(32), key]), 1);
    expect(l.queueRows().map((r) => r['id']), ['2', '1']);
    expect([l.get('register:s'), l.get('token'), l.locked], ['r1', null, <String>[]]);
    final fiscal = Fiscal(l);
    expect(l.vault.openText(fiscal.device('r')!.s('sealed')), sign.secret);
    l.db.close();
  });

  test('skedari i prishur vihet mënjanë dhe aplikacioni hapet', () async {
    var l = await Local.open(f);
    l.set('a', '1');
    l.db.close();
    File(f).writeAsBytesSync([for (var i = 0; i < 9000; i++) i % 251]);
    l = await Local.open(f);
    expect([l.get('a'), l.locked.length], [null, 1]);
    l.db.close();
  });

  test('mbyllja me AES-GCM zbulon ndryshimin dhe çelësin e gabuar', () {
    final k = Vault.create().key, s = Vault.seal(k, utf8.encode('përshëndetje'));
    expect(utf8.decode(Vault.open(k, s)!), 'përshëndetje');
    expect(Vault.open(Vault.create().key, s), isNull);
    s[20] ^= 1;
    expect(Vault.open(k, s), isNull);
    // Vektor i njohur (NIST, rasti 14): çelës dhe nonce zero, 16 zero.
    expect(Vault.open(Uint8List(32), Uint8List.fromList([for (final h in RegExp('..').allMatches('000000000000000000000000cea7403d4d606b6e074ec5d3baf39d18d0d1c8a799996bf0265b98b5d48ab919')) int.parse(h[0]!, radix: 16)])), Uint8List(16));
  });
}

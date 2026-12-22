import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

/// Databaza SQLite në pajisje: sesioni, cilësimet, katalogu dhe radha e veprimeve të padërguara.
class Local {
  Local._(this.db);
  final Database db;

  static Future<Local> open([String? path]) async {
    final file = path ?? '${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}marketetos.db';
    final db = sqlite3.open(file);
    // Skedari përmban sesionin: në kompjuter me disa përdorues ta lexojë vetëm pronari i tij.
    if (Platform.isLinux && file != ':memory:') await Process.run('chmod', ['600', file]);
    db.execute('pragma journal_mode = wal');
    // FULL: një shitje e konfirmuar mbetet edhe nëse kompjuterit i ndërpritet rryma menjëherë pas saj.
    db.execute('pragma synchronous = full');
    db.execute('pragma busy_timeout = 4000');
    if (db.userVersion < 1) {
      db.execute('''
        create table kv (k text primary key, v text not null);
        create table catalog (store_id text primary key, v text not null);
        create table queue (seq integer primary key autoincrement, id text not null unique, business_id text not null, user_name text not null,
          kind text not null, path text not null, payload text not null, total real, created_at text not null, error text, sending integer not null default 0);
      ''');
      db.userVersion = 1;
    }
    if (db.userVersion < 2) {
      db.execute('''
        create table cache (user_id text not null, path text not null, v text not null, at text not null, primary key (user_id, path));
        alter table queue add column user_id text not null default '';
        alter table queue add column title text not null default '';
      ''');
      db.userVersion = 2;
    }
    // Një dërgim i ndërprerë (p.sh. u mbyll aplikacioni) provohet përsëri; id-ja e njëjtë nuk e dyfishon.
    db.execute('update queue set sending = 0');
    return Local._(db);
  }

  String? get(String k) => db.select('select v from kv where k = ?', [k]).firstOrNull?['v'] as String?;
  void set(String k, String? v) => v == null
      ? db.execute('delete from kv where k = ?', [k])
      : db.execute('insert into kv (k, v) values (?, ?) on conflict (k) do update set v = excluded.v', [k, v]);

  Object? json(String k) {
    try {
      return jsonDecode(get(k) ?? 'null');
    } on FormatException {
      return null;
    }
  }

  void setJson(String k, Object? v) => set(k, v == null ? null : jsonEncode(v));
  bool flag(String k) => get(k) == '1';
  void setFlag(String k, bool v) => set(k, v ? '1' : null);

  Object? catalog(String store) {
    final r = db.select('select v from catalog where store_id = ?', [store]).firstOrNull;
    return r == null ? null : jsonDecode(r['v'] as String);
  }

  void setCatalog(String store, Object v) =>
      db.execute('insert into catalog (store_id, v) values (?, ?) on conflict (store_id) do update set v = excluded.v', [store, jsonEncode(v)]);
  void clearCatalogs() => db.execute('delete from catalog');

  /// Ndryshon arkat e ruajtura në çdo katalog, p.sh. kur arka hapet ose mbyllet pa internet.
  void patchRegisters(Map<String, dynamic> Function(Map<String, dynamic>) f) {
    for (final r in db.select('select store_id, v from catalog')) {
      final c = (jsonDecode(r['v'] as String) as Map).cast<String, dynamic>();
      setCatalog(r['store_id'] as String, {...c, 'registers': [for (final x in c['registers'] as List) f((x as Map).cast<String, dynamic>())]});
    }
  }

  /* ── Faqet e lexuara më parë: shihen edhe pa internet ── */
  ({Object? data, DateTime at})? cached(String user, String path) {
    final r = db.select('select v, at from cache where user_id = ? and path = ?', [user, path]).firstOrNull;
    return r == null ? null : (data: jsonDecode(r['v'] as String), at: DateTime.parse(r['at'] as String));
  }

  void setCached(String user, String path, String json) =>
      db.execute('insert into cache (user_id, path, v, at) values (?, ?, ?, ?) on conflict (user_id, path) do update set v = excluded.v, at = excluded.at', [user, path, json, DateTime.now().toUtc().toIso8601String()]);

  /// Ndryshon kopjet e ruajtura, që veprimi i bërë pa internet të shihet menjëherë. Koha e kopjes nuk ndryshon.
  void patchCached(String user, bool Function(String path) which, Object? Function(dynamic data) f) {
    for (final r in db.select('select path, v from cache where user_id = ?', [user])) {
      if (which(r['path'] as String)) db.execute('update cache set v = ? where user_id = ? and path = ?', [jsonEncode(f(jsonDecode(r['v'] as String))), user, r['path']]);
    }
  }

  void clearCached(String user) => db.execute('delete from cache where user_id = ?', [user]);
  void pruneCached() => db.execute('delete from cache where at < ?', [DateTime.now().toUtc().subtract(const Duration(days: 8)).toIso8601String()]);

  /// Të gjitha ose asgjë.
  T tx<T>(T Function() f) {
    db.execute('begin immediate');
    try {
      final r = f();
      db.execute('commit');
      return r;
    } catch (_) {
      db.execute('rollback');
      rethrow;
    }
  }
}

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import 'vault.dart';

/// Databaza SQLite në pajisje: sesioni, cilësimet, katalogu dhe radha e veprimeve të padërguara.
class Local {
  Local._(this.db, this.vault, this._file);
  Database db;
  final Vault vault;
  final String _file;

  /// Të dhëna të mëparshme që kjo pajisje nuk i hap më: çelësi humbi ose skedari u prish. Pronari i hap me çelësin nga serveri.
  late List<String> locked = _locked();
  List<String> _locked() => _file == ':memory:' ? const [] : [for (final f in File(_file).parent.listSync().whereType<File>()) if (f.path.startsWith('$_file.kycur-') && !f.path.endsWith('-wal') && !f.path.endsWith('-shm')) f.path]..sort();

  static bool _plain(File f) {
    final r = f.openSync();
    try {
      return String.fromCharCodes(r.readSync(15)) == 'SQLite format 3';
    } finally {
      r.closeSync();
    }
  }

  static void _unlock(Database db, Uint8List key) {
    db.execute("pragma key = '${Vault.dbKey(key)}'");
    // Pa bibliotekën e duhur «pragma key» nuk bën asgjë dhe të dhënat do të mbeteshin të hapura pa e ditur askush.
    if (db.select('pragma cipher').isEmpty) throw StateError('SQLite pa enkriptim');
    db.select('select count(*) from sqlite_master');
  }

  static Database _connect(File f, Vault v) {
    final had = f.existsSync() && f.lengthSync() > 0, plain = had && _plain(f);
    final db = sqlite3.open(f.path);
    try {
      if (had && !plain) _unlock(db, v.key);
      if (!had && v.encrypted) _unlock(db, v.key);
      if (had && plain == v.encrypted) {
        // Versioni i mëparshëm e ruante të hapur, ose pronari e ndryshoi cilësimin.
        db.execute('pragma journal_mode = delete');
        db.execute(v.encrypted ? "pragma rekey = '${Vault.dbKey(v.key)}'" : "pragma rekey = ''");
        db.execute('vacuum');
      }
      db.select('select count(*) from sqlite_master');
      return db;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  static Future<Local> open([String? path]) async {
    final file = path ?? '${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}marketetos.db';
    final Database db;
    var vault = Vault.create();
    if (file == ':memory:') {
      db = sqlite3.open(file);
    } else {
      final f = File(file), k = File('$file.celes'), known = Vault.load(k);
      vault = known ?? vault;
      if (known == null) vault.save(k);
      Database? opened;
      try {
        opened = _connect(f, vault);
      } on SqliteException catch (e) {
        // 26: nuk hapet me këtë çelës; 11: skedar i prishur. Vihet mënjanë, nuk fshihet kurrë.
        if (!const {11, 26}.contains(e.resultCode)) rethrow;
        final to = '$file.kycur-${DateTime.now().millisecondsSinceEpoch}';
        for (final x in ['', '-wal', '-shm']) {
          if (File('$file$x').existsSync()) File('$file$x').renameSync('$to$x');
        }
        opened = _connect(f, vault);
      }
      db = opened;
    }
    // Skedari përmban sesionin: në kompjuter me disa përdorues ta lexojë vetëm pronari i tij.
    if (Platform.isLinux && file != ':memory:') await Process.run('chmod', ['600', file]);
    _pragmas(db);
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
    if (db.userVersion < 3) {
      db.execute('create table if not exists files (id text primary key, business_id text not null, user_id text not null, path text not null, name text not null, bytes blob not null);');
      db.userVersion = 3;
    }
    if (db.userVersion < 4) {
      db.execute('''
        create table if not exists lan_events (id text primary key, business_id text not null, device text not null, seq integer not null, at text not null, served_at text, body text not null);
        create index if not exists lan_events_device on lan_events (business_id, device, seq);
        create table if not exists lan_seen (business_id text not null, device text not null, seq integer not null, primary key (business_id, device));
        create table if not exists catalog_at (store_id text primary key, at text not null);
      ''');
      db.userVersion = 4;
    }
    // Një dërgim i ndërprerë (p.sh. u mbyll aplikacioni) provohet përsëri; id-ja e njëjtë nuk e dyfishon.
    db.execute('update queue set sending = 0');
    return Local._(db, vault, file);
  }

  /// Ndez ose fik enkriptimin e databazës.
  void setEncrypted(bool on) {
    if (on == vault.encrypted) return;
    db.close();
    final before = vault.encrypted;
    vault.encrypted = on;
    try {
      db = _connect(File(_file), vault);
      vault.save(File('$_file.celes'));
    } catch (_) {
      vault.encrypted = before;
      db = _connect(File(_file), vault);
      rethrow;
    } finally {
      _pragmas(db);
    }
  }

  static void _pragmas(Database db) {
    db.execute('pragma journal_mode = wal');
    // FULL: një shitje e konfirmuar mbetet edhe nëse kompjuterit i ndërpritet rryma menjëherë pas saj.
    db.execute('pragma synchronous = full');
    db.execute('pragma busy_timeout = 4000');
  }

  /// Hap të dhënat e kyçura me njërin nga çelësat e serverit dhe i merr veprimet e padërguara dhe cilësimet që mungojnë.
  /// Kthen sa veprime u kthyen, ose null kur asnjë çelës nuk i hap.
  int? recover(String path, List<Uint8List> keys) {
    for (final key in keys) {
      final old = sqlite3.open(path);
      try {
        _unlock(old, key);
        final n = restoreQueue([for (final r in old.select('select * from queue order by seq')) {...r}]);
        for (final r in old.select("select k, v from kv where k not in ('token', 'me', 'users', 'pins')")) {
          var v = r['v'] as String;
          // Çelësi fiskal ishte mbyllur me çelësin e vjetër të pajisjes.
          if ('${r['k']}'.startsWith('fiscal:')) {
            final d = jsonDecode(v) as Map;
            if (d['sealed'] is String) {
              final open = Vault.open(key, base64Decode(d['sealed'] as String));
              if (open == null) continue;
              v = jsonEncode({...d, 'sealed': vault.sealText(utf8.decode(open))});
            }
          }
          db.execute('insert or ignore into kv (k, v) values (?, ?)', [r['k'], v]);
        }
        old.close();
        for (final x in ['', '-wal', '-shm']) {
          if (File('$path$x').existsSync()) File('$path$x').deleteSync();
        }
        locked = _locked();
        return n;
      } on SqliteException {
        old.close();
      }
    }
    return null;
  }

  static const _columns = ['id', 'business_id', 'user_id', 'user_name', 'kind', 'title', 'path', 'payload', 'total', 'created_at', 'error'];

  /// Fut në radhë veprime nga një kopje. Ato që janë tashmë këtu nuk përsëriten; serveri njeh ato që i ka marrë.
  int restoreQueue(List<Map<String, Object?>> rows) => tx(() {
        var n = 0;
        for (final r in rows) {
          db.execute('insert or ignore into queue (${_columns.join(', ')}) values (${_columns.map((_) => '?').join(', ')})', [for (final c in _columns) c == 'user_id' || c == 'title' ? r[c] ?? '' : r[c]]);
          n += db.updatedRows;
        }
        return n;
      });

  List<Map<String, Object?>> queueRows() => [for (final r in db.select('select ${_columns.join(', ')} from queue order by seq')) {...r}];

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

  /// [fresh]: sapo erdhi nga serveri.
  void setCatalog(String store, Object v, {bool fresh = false}) {
    db.execute('insert into catalog (store_id, v) values (?, ?) on conflict (store_id) do update set v = excluded.v', [store, jsonEncode(v)]);
    if (fresh) db.execute('insert into catalog_at (store_id, at) values (?, ?) on conflict (store_id) do update set at = excluded.at', [store, DateTime.now().toUtc().toIso8601String()]);
  }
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

  bool _inside = false;

  /// Të gjitha ose asgjë.
  T tx<T>(T Function() f) {
    if (_inside) return f();
    db.execute('begin immediate');
    _inside = true;
    try {
      final r = f();
      db.execute('commit');
      return r;
    } catch (_) {
      // Kur mbaron vendi në disk, SQLite e kthen vetë mbrapsht: «rollback» i dytë do ta fshihte gabimin e vërtetë.
      if (!db.autocommit) db.execute('rollback');
      rethrow;
    } finally {
      _inside = false;
    }
  }
}

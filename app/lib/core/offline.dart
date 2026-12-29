import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'api.dart';
import 'local.dart';

class QueueItem {
  QueueItem(Map<String, Object?> r)
      : seq = r['seq'] as int,
        id = r['id'] as String,
        businessId = r['business_id'] as String,
        userId = r['user_id'] as String,
        userName = r['user_name'] as String,
        title = r['title'] as String,
        kind = r['kind'] as String,
        path = r['path'] as String,
        payload = jsonDecode(r['payload'] as String) as Map<String, dynamic>,
        total = (r['total'] as num?)?.toDouble(),
        createdAt = r['created_at'] as String,
        error = r['error'] as String?;
  final int seq;
  final String id, businessId, userId, userName, title, kind, path, createdAt;
  final Map<String, dynamic> payload;
  final double? total;
  final String? error;

  /// Puna e arkës dërgohet nga kushdo që kyçet; veprimet e tjera vetëm nga ai që i bëri.
  bool get till => const {'sale', 'shift', 'close', 'cash', 'buyer'}.contains(kind);
}

/// Puna pa internet: veprimet futen në radhë (SQLite) dhe dërgohen kur kthehet lidhja.
/// Çdo veprim ka id të krijuar në pajisje, prandaj ridërgimi nuk e regjistron dy herë.
class Offline extends ChangeNotifier {
  Offline(this.local, this.api) {
    _refresh();
  }
  final Local local;
  final Api api;

  /// Hyrja e ruajtur e një përdoruesi tjetër në këtë pajisje; null kur ai ka dalë.
  String? Function(String userId) tokenOf = (_) => null;

  /// Hyrja e ruajtur e një përdoruesi tjetër nuk vlen më.
  void Function(String userId) expired = (_) {};

  /* ── Rrjeti lokal ── */

  /// Një veprim u bë këtu, bashkë me atë që ndryshon te shifrat e përbashkëta.
  void Function(QueueItem i, Map<String, dynamic> change, {required bool served}) added = (_, _, {required served}) {};
  void Function(String id, {bool refused, String? now}) finished = (_, {refused = false, now}) {};

  /// Veprimi pret punën e një pajisjeje tjetër.
  bool Function(QueueItem i) held = (_) => false;
  Map<String, dynamic>? _notes;

  /// Shënon çka ndryshon veprimi që po futet në radhë: [what] sipas `Change` te lan.dart.
  void note(String what, Map<String, dynamic> by, [String? store]) {
    final n = _notes;
    if (n == null) return;
    final at = (n[what] ??= <String, dynamic>{}) as Map<String, dynamic>, to = store == null ? at : (at[store] ??= <String, dynamic>{}) as Map<String, dynamic>;
    for (final e in by.entries) {
      to[e.key] = what == 'c' || what == 'p' || e.value is! num ? e.value : ((to[e.key] ?? 0) as num) + (e.value as num);
    }
  }

  QueueItem? _item(String id) => switch (local.db.select('select * from queue where id = ?', [id]).firstOrNull) { null => null, final r => QueueItem(r) };
  Set<String> get queued => {for (final r in local.db.select('select id from queue')) r['id'] as String};

  Map<String, dynamic>? _register(bool Function(Map r) which) {
    for (final c in local.db.select('select store_id, v from catalog')) {
      for (final r in (jsonDecode(c['v'] as String) as Map)['registers'] as List? ?? const []) {
        if (which(r as Map)) return {...r.cast<String, dynamic>(), 'store': c['store_id']};
      }
    }
    return null;
  }

  Map<String, dynamic> _till(Map<String, dynamic>? r, String? shift, {String? at, String? by}) => r == null ? const {} : {'t': {'id': r['id'], 'name': r['name'], 'store': r['store'], 'storeName': r['storeName'], 'shift': shift, 'at': at, 'by': by}};

  Map<String, dynamic> _sold(Map<String, dynamic> sale) {
    final store = _register((r) => r['id'] == sale['registerId'])?['store'] as String?, by = <String, dynamic>{}, credit = [for (final p in sale['payments'] as List? ?? const []) if ((p as Map)['method'] == 'credit') (p['amount'] as num).toDouble()].fold(0.0, (a, b) => a + b);
    for (final i in sale['items'] as List? ?? const []) {
      by['${(i as Map)['productId']}'] = ((by[i['productId']] ?? 0) as num) - (i['qty'] as num);
    }
    return {if (store != null) 's': {store: by}, if (credit > 0 && sale['customerId'] != null) 'd': {'${sale['customerId']}': credit}};
  }

  /// Turni i hapur pa server mori numrin e një turni tjetër: puna që e përmend vazhdon me të riun.
  void rename(String old, String now) {
    if (old == now) return;
    _joined[old] = now;
    local.db.execute('update queue set payload = replace(payload, ?, ?), path = replace(path, ?, ?)', [old, now, old, now]);
    local.patchRegisters((r) => r['shiftId'] == old ? {...r, 'shiftId': now} : r);
    _refresh();
  }

  /// Rritet kur radha u dërgua: faqet e hapura i marrin përsëri të dhënat.
  final sent = ValueNotifier(0);
  List<QueueItem> _items = [];
  List<QueueItem> of(String businessId) => [for (final i in _items) if (i.businessId == businessId) i];
  bool _can(QueueItem i) => i.till || i.userId.isEmpty || i.userId == api.user || tokenOf(i.userId) != null;
  bool waiting(String businessId) => of(businessId).any((i) => i.error == null && _can(i));

  void _refresh() {
    // Shitja që po dërgohet tani nuk quhet «e padërguar».
    _items = [for (final r in local.db.select('select * from queue where sending = 0 order by seq')) QueueItem(r)];
    notifyListeners();
  }

  /// Pas një rikthimi nga kopja.
  void reload() => _refresh();

  /// Kur u bë veprimi më i vjetër që ende pret; null kur s'ka asnjë.
  DateTime? oldest(String businessId) => switch (of(businessId)) { [final i, ...] => DateTime.tryParse(i.createdAt), _ => null };

  void _insert({required String id, required String businessId, String userId = '', required String userName, required String kind, String title = '', required String path, required Map<String, dynamic> payload, double? total, required String createdAt, bool sending = false}) =>
      local.db.execute('insert into queue (id, business_id, user_id, user_name, kind, title, path, payload, total, created_at, sending) values (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [id, businessId, userId, userName, kind, title, path, jsonEncode(payload), total, createdAt, sending ? 1 : 0]);

  void addShift({required String businessId, String userId = '', required String userName, required Map<String, dynamic> payload}) {
    _insert(id: payload['id'] as String, businessId: businessId, userId: userId, userName: userName, kind: 'shift', title: 'Hapje arke', path: '/shifts/open', payload: {...payload, 'join': true}, createdAt: payload['openedAt'] as String);
    added(_item(payload['id'] as String)!, _till(_register((r) => r['id'] == payload['registerId']), payload['id'] as String, at: payload['openedAt'] as String, by: userName), served: false);
    _refresh();
  }

  /// Një veprim që mund të bëhet edhe pa internet. Kthen përgjigjen e serverit, ose null kur mbeti në radhë.
  /// [queued] ndryshon kopjet lokale, që veprimi të shihet menjëherë në pajisje.
  Future<Map<String, dynamic>?> send(String kind, String title, String path, Map<String, dynamic> body, {required String businessId, required String userId, required String userName, String? key, double? total, void Function()? queued}) async {
    await settle(businessId);
    path = _live(path);
    final id = key ?? const Uuid().v4();
    if (api.online.value && !waiting(businessId)) {
      try {
        return (await api.call(path, body: body, key: id) as Map?)?.cast<String, dynamic>() ?? {};
      } on NetworkError {
        // Ndoshta mbërriti, ndoshta jo: hyn në radhë me të njëjtin çelës, prandaj nuk kryhet dy herë.
      }
    }
    var change = kind == 'close' ? _till(_register((r) => r['shiftId'] != null && path.contains('${r['shiftId']}')), null) : <String, dynamic>{};
    try {
      _notes = {};
      local.tx(() {
        _insert(id: id, businessId: businessId, userId: userId, userName: userName, kind: kind, title: title, path: path, payload: body, total: total, createdAt: api.now.toUtc().toIso8601String());
        queued?.call();
      });
      change = {...change, ..._notes!};
    } finally {
      _notes = null;
    }
    added(_item(id)!, change, served: false);
    _refresh();
    _next(businessId);
    return null;
  }

  /// Heq një veprim që serveri e refuzoi. Shitjet nuk hiqen: paratë dhe malli kanë lëvizur vërtet.
  void drop(QueueItem i) {
    if (i.error == null || i.kind == 'sale') return;
    _delete(i.id);
    _refresh();
  }

  /// Vendos gjendjen e arkave sipas asaj që pret ende në radhë.
  Map<String, dynamic> overlay(Map<String, dynamic> catalog, String businessId) {
    final waiting = [for (final q in of(businessId)) if (q.error == null && (q.kind == 'shift' || q.kind == 'close')) q];
    if (waiting.isEmpty) return catalog;
    return {
      ...catalog,
      'registers': [
        for (final r in catalog['registers'] as List)
          waiting.fold<Map<String, dynamic>>((r as Map).cast(), (r, q) => q.kind == 'close'
              ? (q.path.contains('${r['shiftId']}') && r['shiftId'] != null ? {...r, 'shiftId': null} : r)
              : (r['id'] == q.payload['registerId'] && r['shiftId'] == null ? {...r, 'shiftId': q.id, 'openedAt': q.createdAt, 'openedBy': q.userName} : r)),
      ],
    };
  }

  /// Turnet e hapura pa internet që iu bashkuan një turni tjetër: puna që nis pas dërgimit merr id-në e re.
  final _joined = <String, String>{};
  String _live(String text) => _joined.entries.fold(text, (t, e) => t.replaceAll(e.key, e.value));

  Future<void>? _running;

  /// Para një veprimi të ri: i jep radhës pak kohë të dërgohet, por klienti në arkë nuk e pret atë. Pa lidhje nuk pritet fare.
  /// Kur radha mbetet, veprimi i ri hyn pas saj.
  Future<void> settle(String businessId) async {
    // Pa lidhje e provon kontrolli i rregullt, çdo 15 sekonda.
    if (waiting(businessId) && api.online.value) await sync(businessId).timeout(const Duration(seconds: 2), onTimeout: () {});
  }

  /// Çka hyri në radhë gjatë një dërgimi niset sapo ai të mbarojë.
  void _next(String businessId) {
    if (_running != null) unawaited(sync(businessId));
  }

  /// Dërgon radhën me renditje. Ndalet kur s'ka rrjet; veprimet e refuzuara mbeten të dukshme, nuk fshihen vetë.
  /// Kur një dërgim është në punë, pritet dhe pastaj dërgohet edhe çka hyri ndërkohë.
  Future<void> sync(String businessId, {bool retryFailed = false}) async {
    if (_running case final r?) {
      await r;
      if (!api.online.value || !retryFailed && !waiting(businessId)) return;
    }
    await (_running ??= _sync(businessId, retryFailed).whenComplete(() {
      _running = null;
      _refresh();
    }));
  }

  Future<void> _sync(String businessId, bool retryFailed) async {
    _refresh();
    var done = false, stuck = false, broken = 0;
    for (final seq in [for (final i in of(businessId)) i.seq]) {
      // Lexohet përsëri: një turn i bashkuar ndryshon veprimet që vijnë pas tij.
      final row = local.db.select('select * from queue where seq = ?', [seq]).firstOrNull;
      if (row == null) continue;
      final it = QueueItem(row);
      if ((it.error != null && !retryFailed) || !_can(it)) continue;
      // Shitjet shkojnë gjithmonë; veprimet e tjera ruajnë radhën pas atij që pret një pajisje tjetër.
      if (stuck && it.kind != 'sale') continue;
      if (held(it)) {
        stuck |= it.kind != 'sale';
        continue;
      }
      final other = it.userId.isNotEmpty && it.userId != api.user, as = other ? tokenOf(it.userId) : null;
      final body = other && as == null && it.kind != 'sale' && it.kind != 'shift' ? {...it.payload, 'note': '${it.payload['note'] ?? ''} (${it.userName})'.trim()} : it.payload;
      try {
        final r = await api.call(it.path, body: body, key: it.kind == 'sale' || it.kind == 'shift' ? null : it.id, at: it.createdAt, as: as);
        local.tx(() {
          _delete(it.id);
          // Arka ishte hapur ndërkohë nga një pajisje tjetër: puna i bashkohet atij turni. Po ashtu biznesi me të njëjtin NUI.
          if ((it.kind == 'shift' || it.kind == 'buyer') && r is Map && r['id'] is String && r['id'] != it.id) {
            _joined[it.id] = r['id'] as String;
            local.db.execute('update queue set payload = replace(payload, ?, ?), path = replace(path, ?, ?)', [it.id, r['id'], it.id, r['id']]);
          }
        });
        finished(it.id, now: it.kind == 'shift' && r is Map && r['id'] != it.id ? r['id'] as String? : null);
        done = true;
      } on NetworkError {
        break;
      } on ApiError catch (e) {
        if (e.status == 401 && as != null) {
          expired(it.userId);
          continue;
        }
        if (const {401, 402, 429}.contains(e.status) || e.code == 'must_change_password' || e.code == 'two_step_required') break;
        if (e.status >= 500) {
          // Gabim i serverit te ky veprim: provohet më vonë, por shitjet e tjera nuk mbeten peng i tij.
          if (++broken >= 3) break;
          stuck |= it.kind != 'sale';
          continue;
        }
        local.db.execute('update queue set error = ? where seq = ?', [e.message, it.seq]);
        if (it.error == null) finished(it.id, refused: it.kind != 'sale');
      }
    }
    if (await _files(businessId)) done = true;
    if (done) sent.value++;
  }

  /// Ruan një foto ose PDF derisa të kthehet interneti; ngarkohet pasi të jetë dërguar veprimi të cilit i takon.
  void keep(String path, String name, Uint8List bytes, {required String businessId, required String userId}) =>
      local.db.execute('insert into files (id, business_id, user_id, path, name, bytes) values (?, ?, ?, ?, ?, ?)', [const Uuid().v4(), businessId, userId, path, name, bytes]);

  int files(String businessId) => local.db.select('select count(*) as n from files where business_id = ?', [businessId]).first['n'] as int;

  Future<bool> _files(String businessId) async {
    var any = false;
    for (final f in local.db.select('select id, user_id, path, name, bytes from files where business_id = ?', [businessId])) {
      final path = f['path'] as String, user = f['user_id'] as String, as = user == api.user ? null : tokenOf(user);
      if (user != api.user && as == null || local.db.select('select 1 from queue where payload like ?', ['%${path.split('/')[3]}%']).isNotEmpty) continue;
      try {
        await api.upload(path, f['name'] as String, f['bytes'] as Uint8List, as: as);
        any = true;
      } on NetworkError {
        break;
      } on ApiError catch (e) {
        if (const {401, 402, 429}.contains(e.status) || e.status >= 500) break;
      } on Fail {
        // I papranueshëm: nuk provohet përsëri.
      }
      local.db.execute('delete from files where id = ?', [f['id']]);
    }
    return any;
  }

  void _delete(String id) => local.db.execute('delete from queue where id = ?', [id]);

  /// Shitja shkruhet në pajisje para se të dërgohet dhe shporta zbrazet në të njëjtin transaksion:
  /// nëse aplikacioni ose rryma ndërpritet në mes, shitja as nuk humbet, as nuk përsëritet.
  /// Kthen numrin e shitjes, ose null kur mbeti në radhë.
  Future<int?> sell(Map<String, dynamic> sale, {required String businessId, String userId = '', required String userName, required double total, required void Function() clearCart, required void Function() restoreCart, void Function(Map r)? served}) async {
    await settle(businessId);
    final direct = api.online.value && !waiting(businessId);
    if (sale['shiftId'] != null) sale = {...sale, 'shiftId': _live('${sale['shiftId']}')};
    final id = sale['id'] as String;
    local.tx(() {
      _insert(id: id, businessId: businessId, userId: userId, userName: userName, kind: 'sale', path: '/sales', payload: {...sale, 'offline': true}, total: total, createdAt: sale['soldAt'] as String, sending: direct);
      clearCart();
    });
    if (direct) {
      try {
        // Pas 5 sekondash klienti nuk pret më: shitja mbetet në radhë, dhe i njëjti numër nuk regjistrohet dy herë.
        // Shitjet tjera nuk e provojnë serverin derisa ai të përgjigjet te kontrolli i rregullt.
        final r = await api.call('/sales', body: {...sale, 'offline': false}).timeout(const Duration(seconds: 5), onTimeout: () {
          api.online.value = false;
          throw const NetworkError();
        }) as Map;
        if (_item(id) case final i?) added(i, _sold(sale), served: true);
        _delete(id);
        served?.call(r);
        return (r['number'] as num).toInt();
      } on Object catch (e) {
        // Serveri nuk u arrit, ose është i prishur vetë: klienti nuk pret, shitja mbetet në pajisje.
        if (e is! NetworkError && !(e is ApiError && e.status >= 500)) {
          local.tx(() {
            _delete(id);
            restoreCart();
          });
          rethrow;
        }
        local.db.execute('update queue set sending = 0 where id = ?', [id]);
        added(_item(id)!, _sold(sale), served: false);
      }
    }
    if (!direct) added(_item(id)!, _sold(sale), served: false);
    _refresh();
    _next(businessId);
    return null;
  }
}

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'local.dart';

class QueueItem {
  QueueItem(Map<String, Object?> r)
      : seq = r['seq'] as int,
        id = r['id'] as String,
        businessId = r['business_id'] as String,
        userName = r['user_name'] as String,
        kind = r['kind'] as String,
        path = r['path'] as String,
        payload = jsonDecode(r['payload'] as String) as Map<String, dynamic>,
        total = (r['total'] as num?)?.toDouble(),
        createdAt = r['created_at'] as String,
        error = r['error'] as String?;
  final int seq;
  final String id, businessId, userName, kind, path, createdAt;
  final Map<String, dynamic> payload;
  final double? total;
  final String? error;
}

/// Puna pa internet: veprimet e arkës futen në radhë (SQLite) dhe dërgohen kur kthehet lidhja.
/// Çdo veprim ka id të krijuar në pajisje, prandaj ridërgimi nuk e regjistron dy herë.
class Offline extends ChangeNotifier {
  Offline(this.local, this.api) {
    _refresh();
  }
  final Local local;
  final Api api;
  List<QueueItem> _items = [];
  List<QueueItem> of(String businessId) => [for (final i in _items) if (i.businessId == businessId) i];
  bool waiting(String businessId) => of(businessId).any((i) => i.error == null);

  void _refresh() {
    // Shitja që po dërgohet tani nuk quhet «e padërguar».
    _items = [for (final r in local.db.select('select * from queue where sending = 0 order by seq')) QueueItem(r)];
    notifyListeners();
  }

  void _insert({required String id, required String businessId, required String userName, required String kind, required String path, required Map<String, dynamic> payload, double? total, required String createdAt, bool sending = false}) =>
      local.db.execute('insert into queue (id, business_id, user_name, kind, path, payload, total, created_at, sending) values (?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [id, businessId, userName, kind, path, jsonEncode(payload), total, createdAt, sending ? 1 : 0]);

  void addShift({required String businessId, required String userName, required Map<String, dynamic> payload}) {
    _insert(id: payload['id'] as String, businessId: businessId, userName: userName, kind: 'shift', path: '/shifts/open', payload: payload, createdAt: payload['openedAt'] as String);
    _refresh();
  }

  Future<void>? _running;

  /// Dërgon radhën me renditje. Ndalet kur s'ka rrjet; veprimet e refuzuara mbeten të dukshme, nuk fshihen vetë.
  Future<void> sync(String businessId, {bool retryFailed = false}) =>
      _running ??= _sync(businessId, retryFailed).whenComplete(() {
        _running = null;
        _refresh();
      });

  Future<void> _sync(String businessId, bool retryFailed) async {
    _refresh();
    for (final it in of(businessId)) {
      if (it.error != null && !retryFailed) continue;
      try {
        await api.call(it.path, body: it.payload);
        _delete(it.id);
      } on NetworkError {
        break;
      } on ApiError catch (e) {
        if (const {401, 402, 429}.contains(e.status) || e.status >= 500 || e.code == 'must_change_password') break;
        // Arka ishte hapur ndërkohë nga një pajisje tjetër: shitjet do t'i bashkohen atij turni.
        if (it.kind == 'shift' && e.status == 409) {
          _delete(it.id);
        } else {
          local.db.execute('update queue set error = ? where seq = ?', [e.message, it.seq]);
        }
      }
    }
  }

  void _delete(String id) => local.db.execute('delete from queue where id = ?', [id]);

  /// Shitja shkruhet në pajisje para se të dërgohet dhe shporta zbrazet në të njëjtin transaksion:
  /// nëse aplikacioni ose rryma ndërpritet në mes, shitja as nuk humbet, as nuk përsëritet.
  /// Kthen numrin e shitjes, ose null kur mbeti në radhë.
  Future<int?> sell(Map<String, dynamic> sale, {required String businessId, required String userName, required double total, required void Function() clearCart, required void Function() restoreCart}) async {
    if (waiting(businessId)) await sync(businessId);
    final direct = api.online.value && !waiting(businessId);
    final id = sale['id'] as String;
    local.tx(() {
      _insert(id: id, businessId: businessId, userName: userName, kind: 'sale', path: '/sales', payload: {...sale, 'offline': true}, total: total, createdAt: sale['soldAt'] as String, sending: direct);
      clearCart();
    });
    if (direct) {
      try {
        final r = await api.call('/sales', body: {...sale, 'offline': false}) as Map;
        _delete(id);
        return (r['number'] as num).toInt();
      } on NetworkError {
        local.db.execute('update queue set sending = 0 where id = ?', [id]);
      } catch (_) {
        local.tx(() {
          _delete(id);
          restoreCart();
        });
        rethrow;
      }
    }
    _refresh();
    return null;
  }
}

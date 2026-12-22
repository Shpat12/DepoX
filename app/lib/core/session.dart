import 'dart:async';

import 'package:flutter/widgets.dart';

import 'api.dart';
import 'json.dart';
import 'local.dart';
import 'offline.dart';

enum Stage { opening, server, login, ready }

late final Local local;
late final Api api;
late final Offline offline;
late final Session session;

class Session extends ChangeNotifier with WidgetsBindingObserver {
  Session() {
    api.onUnauthorized = _signedOut;
    WidgetsBinding.instance.addObserver(this);
    Timer.periodic(const Duration(seconds: 15), (_) => tick());
  }

  /// PIN-i i ekranit i takon përdoruesit që doli.
  void Function() onSignedOut = () {};

  Stage stage = Stage.opening;
  J? _me;
  J get me => _me!;
  J get business => me.j('business');
  String get businessId => business.s('id');
  List<J> get stores => _me!.l('stores');
  bool get superAdmin => me.s('kind') == 'super_admin';
  bool can(String p) => me.ss('permissions').contains(p);
  bool canAny(List<String> p) => p.isEmpty || p.any(can);

  /// Filtri i pikës; bosh = të gjitha pikat.
  String get storeId {
    final id = local.get('store') ?? '';
    return stores.any((s) => s.s('id') == id) ? id : (stores.length == 1 ? stores.first.s('id') : '');
  }

  /// Pika konkrete për veprime (kur filtri është «të gjitha», e para).
  J get store => stores.firstWhere((s) => s.s('id') == storeId, orElse: () => stores.first);
  void setStore(String id) {
    local.set('store', id);
    notifyListeners();
  }

  Future<void> start() async {
    if (api.base.isEmpty) return _to(Stage.server);
    if (api.token == null) return _to(Stage.login);
    // Hapet menjëherë me përdoruesin e fundit; serveri konfirmohet në prapavijë, që arka të mos presë rrjetin.
    final saved = local.json('me');
    if (saved != null) {
      _me = J.of(saved);
      _to(Stage.ready);
    }
    await refresh().catchError((_) {});
    if (_me == null) _to(Stage.login);
    unawaited(tick());
  }

  Future<void> refresh() async {
    final m = await api.call('/auth/me');
    local.setJson('me', m);
    _me = J.of(m);
    _to(Stage.ready);
  }

  void _to(Stage s) {
    stage = s;
    notifyListeners();
  }

  Future<void> connect(String address, {String? trust}) async {
    await api.connect(address, trust: trust);
    _to(Stage.login);
  }

  void changeServer() {
    api.forget();
    _to(Stage.server);
  }

  Future<void> login(String user, String password) async {
    final r = await api.call('/auth/login', body: {'username': user, 'password': password}) as Map;
    api.setToken(r['token'] as String);
    await refresh();
    unawaited(tick());
  }

  Future<void> logout() async {
    await api.call('/auth/logout', method: 'POST');
    _leave();
  }

  /// Kur serveri ka marrë adresë tjetër: dalja bëhet vetëm në pajisje, sepse adresa e vjetër nuk përgjigjet më.
  void moveServer() {
    _leave();
    changeServer();
  }

  void _leave() {
    // Shporta nuk i mbetet përdoruesit tjetër; shitjet e padërguara ruhen derisa të dërgohen.
    for (final k in ['cart', 'held', 'lastReceipt']) {
      local.set(k, null);
    }
    _signedOut();
  }

  void _signedOut() {
    api.setToken(null);
    local.set('me', null);
    // Katalogu ka edhe borxhet e klientëve: fshihet edhe kur llogaria mbyllet nga largësia, p.sh. telefon i humbur.
    local.clearCatalogs();
    _me = null;
    onSignedOut();
    if (stage != Stage.server) _to(Stage.login);
  }

  bool _ticking = false;
  Future<void> tick() async {
    if (stage != Stage.ready || _ticking) return;
    _ticking = true;
    try {
      if (!api.online.value) await refresh();
      if (!superAdmin && offline.waiting(businessId)) await offline.sync(businessId);
    } catch (_) {
      // Pa lidhje: provohet përsëri pas pak.
    } finally {
      _ticking = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(tick());
  }
}

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'api.dart';
import 'dates.dart';
import 'fiscal.dart';
import 'json.dart';
import 'lan.dart';
import 'local.dart';
import 'money.dart';
import 'offline.dart';
import 'read.dart';
import 'spare.dart';
import 'update.dart';

enum Stage { opening, server, setup, login, ready }

late final Local local;
late final Api api;
late final Offline offline;
late final Lan lan;
late final PhotoReader photoReader;
late final Updater updater;
late final Session session;
late final Fiscal fiscal;
late final Spare spare;

class Session extends ChangeNotifier with WidgetsBindingObserver {
  Session() {
    api.onUnauthorized = _signedOut;
    api.onTwoStep = () => refresh().ignore();
    offline.tokenOf = (id) => users[id]?.sn('token');
    offline.expired = (id) {
      _forget(id);
      onSignedOut(id);
    };
    WidgetsBinding.instance.addObserver(this);
    Timer.periodic(const Duration(seconds: 15), (_) => tick());
  }

  /// PIN-i i ekranit i takon përdoruesit që doli.
  void Function(String userId) onSignedOut = (_) {};

  Stage stage = Stage.opening;
  J? _me;
  J get me => _me!;
  String get uid => _me?.s('id') ?? '';
  J get business => me.j('business');
  String get businessId => business.s('id');
  List<J> get stores => _me?.l('stores') ?? const [];
  bool get superAdmin => me.s('kind') == 'super_admin';
  /// Pas daljes një faqe që po mbyllet pyet edhe një herë: askush nuk ka asnjë të drejtë.
  bool can(String p) => _me?.ss('permissions').contains(p) ?? false;
  bool canAny(List<String> p) => p.isEmpty || p.any(can);

  /// Serveri ende nuk ka pjesët e reja: shfaqet një njoftim për përditësim.
  bool get oldServer => _me != null && !superAdmin && !business.m.containsKey('stockPolicy');

  /// Hyri me PIN mbi një përdorues tjetër: arka hapet menjëherë.
  bool switched = false;

  /// Shporta dhe kuponi i fundit janë të secilit përdorues veçmas.
  String own(String k) => '$k:$uid';

  /* ── Përdoruesit e kësaj pajisjeje, që ndërrohen me PIN ── */
  Map<String, J> get users => {for (final e in (local.json('users') as Map? ?? const {}).entries) '${e.key}': J.of(e.value)};
  void _remember() {
    if (superAdmin) return;
    local.setJson('users', {...users, uid: J({'name': me.s('name'), 'token': api.token, 'me': me.m})});
  }

  void _forget(String id) {
    final u = {...users}..remove(id);
    local.setJson('users', u.isEmpty ? null : u);
    local.clearCached(id);
    // Katalogu ka edhe borxhet e klientëve: fshihet edhe kur llogaria mbyllet nga largësia, p.sh. telefon i humbur.
    if (u.isEmpty) local.clearCatalogs();
  }

  /// Hapet llogaria e ruajtur; PIN-in e ka kontrolluar kyçja e ekranit.
  void switchTo(String id) {
    final u = users[id];
    if (u == null) return;
    api.setToken(u.s('token'));
    local.setJson('me', u.m['me']);
    _use(u.j('me'));
    switched = true;
    _warmed = null;
    _to(Stage.ready);
    unawaited(refresh().then((_) => tick()).catchError((_) {}));
    // Hyrja me PIN bëhet në pajisje: serveri e mëson që historia të jetë e plotë.
    unawaited(act('Hyrje me PIN', '/auth/entered', {'where': _here}).then((_) {}, onError: (_) {}));
  }

  /// Emri i kësaj pajisjeje te historia.
  static String get _here => Platform.localHostname.length > 60 ? Platform.localHostname.substring(0, 60) : Platform.localHostname;

  /// Hap faqen e kyçjes pa e nxjerrë përdoruesin e tanishëm: ai kthehet me PIN.
  void another() {
    api.setToken(null);
    local.set('me', null);
    _drop();
    _to(Stage.login);
  }

  void _use(J m) {
    _me = m;
    api.user = m.s('id');
  }

  void _drop() {
    _me = null;
    api.user = '';
    switched = false;
    _warmed = null;
    securing = false;
    fresh = null;
  }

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
    unawaited(warm());
  }

  Future<void> start() async {
    if (api.base.isEmpty) return _to(Stage.server);
    if (api.token == null) return _to(Stage.login);
    // Hapet menjëherë me përdoruesin e fundit; serveri konfirmohet në prapavijë, që arka të mos presë rrjetin.
    final saved = local.json('me');
    if (saved != null) {
      _use(J.of(saved));
      _to(Stage.ready);
    }
    await refresh().catchError((_) {});
    if (_me == null) _to(Stage.login);
    unawaited(tick());
  }

  Future<void> refresh() async {
    final sent = api.token;
    final m = await api.call('/auth/me');
    // Ndërkohë mund të jetë ndërruar përdoruesi.
    if (sent != api.token) return;
    local.setJson('me', m);
    _use(J.of(m));
    _remember();
    _to(Stage.ready);
  }

  void _to(Stage s) {
    stage = s;
    if (s != Stage.ready || superAdmin) unawaited(lan.stop());
    notifyListeners();
  }

  Future<void> connect(String address, {String? trust}) async {
    await api.connect(address, trust: trust);
    _to(api.setup ? Stage.setup : Stage.login);
  }

  /// Serveri mund të jetë krijuar nga e para pasi kjo pajisje u lidh me të.
  Future<void> look() async {
    final d = await api.call('/info');
    if (stage == Stage.login && d is Map && d['setup'] == true) _to(Stage.setup);
  }

  /// Po lidhen email-i dhe telefoni: paneli hapet pasi të mbarojnë.
  bool securing = false;

  /// Fjalëkalimi i sapo zgjedhur, vetëm në memorie, që hapat e parë të mos e kërkojnë përsëri.
  String? fresh;

  void secure() {
    securing = true;
    notifyListeners();
  }

  void secured() {
    securing = false;
    fresh = null;
    notifyListeners();
    unawaited(tick());
  }

  /// Pas fjalëkalimit të parë: pronari vazhdon me email-in dhe telefonin.
  Future<void> chosen(String password) async {
    fresh = password;
    securing = superAdmin || me.s('kind') == 'owner';
    await refresh();
    if (!securing && !me.b('twoStepDue')) fresh = null;
  }

  /// Hyrja me sesionin që dha serveri pas krijimit ose rivendosjes.
  Future<void> enter(String token, {String? fresh}) async {
    api.setToken(token);
    this.fresh = fresh;
    securing = fresh != null;
    await refresh();
    unawaited(tick());
  }

  void changeServer() {
    api.forget();
    _to(Stage.server);
  }

  Future<void> login(String user, String password, {String? code, String? ticket, bool trust = false}) async {
    final mark = 'trust:${user.toLowerCase()}';
    final r = await api.call('/auth/login', body: {'username': user, 'password': password, 'code': code, 'ticket': ticket, 'device': local.get(mark), 'trust': trust, 'where': _here}) as Map;
    if (r['device'] case final String d) local.set(mark, d);
    api.setToken(r['token'] as String);
    fresh = password;
    await refresh();
    if (!me.b('twoStepDue')) fresh = null;
    unawaited(tick());
  }

  Future<void> logout() async {
    await api.call('/auth/logout', method: 'POST');
    leaveHere();
  }

  /// Kur serveri ka marrë adresë tjetër: dalja bëhet vetëm në pajisje, sepse adresa e vjetër nuk përgjigjet më.
  void moveServer() {
    // Hyrjet e të tjerëve vlejnë vetëm te serveri i vjetër.
    for (final id in users.keys.toList()) {
      if (id != uid) {
        _forget(id);
        onSignedOut(id);
      }
    }
    leaveHere();
    changeServer();
  }

  /// Dalja vetëm në këtë pajisje. Shitjet e padërguara ruhen derisa të dërgohen.
  void leaveHere() {
    for (final k in ['cart', 'held', 'lastReceipt', 'asked']) {
      local.set(own(k), null);
    }
    _signedOut();
  }

  void _signedOut() {
    final id = uid;
    api.setToken(null);
    local.set('me', null);
    _forget(id);
    _drop();
    onSignedOut(id);
    if (stage != Stage.server) _to(Stage.login);
  }

  /// Logoja e faturës mbahet në pajisje dhe merret përsëri vetëm kur ndryshon.
  Future<void> loadLogo() async {
    final key = 'logo:$businessId', now = business.sn('logoHash'), old = local.json(key);
    if ((old is Map ? old['hash'] : null) == now) return;
    if (now == null) return local.set(key, null);
    final png = J.of(await api.call('/settings/logo')).sn('png');
    if (png != null) local.setJson(key, {'hash': now, 'png': png});
  }

  bool _ticking = false;
  int _ticks = 0;
  Future<void> tick() async {
    if (stage != Stage.ready || _ticking) return;
    if (_ticks % 8 == 0) api.markClock();
    _ticking = true;
    try {
      if (!superAdmin) {
        lan.user = me.s('name');
        await lan.start(businessId);
      }
      if (!api.online.value) await refresh();
      if (stage == Stage.ready && !superAdmin) {
        if (offline.waiting(businessId) || offline.files(businessId) > 0) await offline.sync(businessId);
        // Pajisja mund të jetë kthyer në rrjetin e marketit.
        if (_ticks++ % 4 == 0) await api.prefer();
        if (_ticks % 20 == 1 && api.online.value) await lan.hello().onError<ApiError>((_, _) {});
        await loadLogo();
        // Me kuponin fiskal të ndezur të dhënat në pajisje janë gjithmonë të enkriptuara.
        if (business.s('fiscalMode') == 'live' && !local.vault.encrypted) local.setEncrypted(true);
        if (_warmed == null || DateTime.now().difference(_warmed!).inMinutes >= 15) await warm();
        unawaited(updater.daily());
      }
    } catch (_) {
      // Pa lidhje: provohet përsëri pas pak.
    } finally {
      _ticking = false;
    }
  }

  DateTime? _warmed;
  bool _warming = false;

  /// Merr që më parë gjithçka që i duhet këtij përdoruesi pa internet: katalogun e arkës, produktet dhe faqet e tij.
  /// Kështu arka hapet edhe në pajisjen ku nuk është hapur kurrë.
  Future<void> warm() async {
    if (_warming || stage != Stage.ready || superAdmin || stores.isEmpty || !api.online.value || me.b('mustChangePassword') || me.b('twoStepDue')) return;
    _warming = true;
    final who = uid, business = businessId, sid = storeId, shop = store.s('id');
    final month = '${today().substring(0, 8)}01';
    try {
      if (can('pos.sell')) {
        for (final s in stores) {
          final c = (await api.call('/pos/catalog?storeId=${s.s('id')}') as Map).cast<String, dynamic>();
          if (uid != who) return;
          local.setCatalog(s.s('id'), offline.overlay(c, business), fresh: true);
        }
      }
      if (canAny(['sales.refund', 'sales.void'])) {
        for (final s in J.list(await api.call('/sales/recent${qs({'storeId': sid})}'))) {
          if (uid != who) return;
          local.setCached(who, '/sales/${s.s('id')}', s.text());
        }
      }
      for (final (perms, path) in <(List<String>, String)>[
        ([], '/dashboard${qs({'storeId': sid})}'),
        (['products.manage', 'products.price', 'stock.view', 'stock.adjust', 'supply.manage'], '/products?storeId=$shop'),
        (['products.manage', 'products.price'], '/products${qs({'storeId': sid})}'),
        ([], '/categories'),
        (['pos.sell', 'expenses.manage', 'supply.manage', 'supply.pay', 'customers.manage', 'sales.refund'], '/settings/open-registers'),
        (['sales.view', 'pos.sell'], '/sales${qs({'storeId': sid, 'from': today(), 'to': today(), 'page': 0})}'),
        (['sales.view'], '/staff/names'),
        (['customers.manage'], '/customers'),
        (['supply.manage', 'supply.pay'], '/supply/suppliers'),
        (['supply.manage'], '/supply/purchases${qs({'storeId': sid, 'from': today(-30), 'to': today()})}'),
        (['supply.manage'], '/supply/orders${qs({'storeId': sid})}'),
        (['stock.view'], '/stock/expiring?storeId=$shop&days=30'),
        (['shifts.manage', 'pos.sell'], '/shifts${qs({'storeId': sid, 'from': today(-6), 'to': today()})}'),
        (['shifts.manage'], '/reports/day${qs({'storeId': shop, 'date': today()})}'),
        (['expenses.manage'], '/expenses/recurring${qs({'storeId': sid})}'),
        (['expenses.manage', 'supply.pay'], '/reports/week${qs({'storeId': sid})}'),
        (['stock.adjust'], '/stock/today?storeId=$shop'),
        ([], '/staff/clock'),
        (['expenses.manage'], '/expenses${qs({'storeId': sid, 'from': month, 'to': today()})}'),
        if (can('products.cost')) (['reports.view'], '/reports/finance${qs({'storeId': sid, 'from': month, 'to': today()})}'),
        (['reports.view'], '/reports/sales${qs({'storeId': sid, 'from': today(-29), 'to': today(), 'group': 'day'})}'),
      ]) {
        if (uid != who) return;
        if (canAny(perms)) await api.call(path).then((_) {}, onError: (Object e) => e is ApiError ? null : throw e);
      }
      local.pruneCached();
      await api.learn().onError<ApiError>((_, _) {}); // serveri i vjetër nuk e ka
      await saveDevice();
      if (me.s('kind') == 'owner') await spare.daily(api, business, session.business.s('name'));
      if (uid == who) _warmed = DateTime.now();
    } catch (_) {
      // Pjesa tjetër merret herën tjetër.
    } finally {
      _warming = false;
    }
  }

  /// Kopja e çelësit të pajisjes te serveri, që të dhënat të hapen edhe nëse Windows-i e humb.
  Future<void> saveDevice() async {
    // Edhe pas një përditësimi: versioni i ri shënohet te historia.
    final version = await updater.current().then<String?>((v) => '$v (${Platform.operatingSystem})').catchError((_) => null), mark = 'device:$businessId', id = '${local.vault.id} $version';
    if (local.get(mark) == id) return;
    await api.call('/devices/${local.vault.id}', method: 'PUT', body: {'name': Platform.localHostname.isEmpty ? 'Pajisje' : Platform.localHostname, 'secret': local.vault.secret, 'version': version});
    local.set(mark, id);
  }

  /// Një veprim që punon edhe pa internet; null do të thotë që pret në pajisje.
  Future<Map<String, dynamic>?> act(String title, String path, Map<String, dynamic> body, {String kind = 'act', String? key, double? total, void Function()? queued}) =>
      offline.send(kind, title, path, body, businessId: businessId, userId: uid, userName: me.s('name'), key: key, total: total, queued: queued);

  /// Stoku i ruajtur në pajisje, pas një veprimi pa internet. [set] = sasia e re, përndryshe ndryshimi.
  void patchStock(String store, Map<String, double> by, {bool set = false}) {
    offline.note(set ? 'c' : 's', by, store);
    Object? change(dynamic list) => [
          for (final p in list as List)
            switch (by[(p as Map)['id']]) { null => p, final q => {...p, 'qty': round3(set ? q : (p['qty'] as num).toDouble() + q)} },
        ];
    local.patchCached(uid, (p) => p == '/products?storeId=$store', change);
    if (local.catalog(store) case final Map c?) local.setCatalog(store, {...c, 'products': change(c['products'])});
  }

  /// Borxhi i klientit në kopjet e pajisjes: te «Klientët» dhe te arka.
  void patchDebt(String customer, double by) {
    offline.note('d', {customer: by});
    patchField((p) => p == '/customers', customer, 'balance', by);
    for (final s in stores) {
      final c = local.catalog(s.s('id'));
      if (c is! Map) continue;
      local.setCatalog(s.s('id'), {...c.cast<String, dynamic>(), 'customers': [for (final x in J.of(c).l('customers')) x.s('id') == customer ? {...x.m, 'balance': euro(cents(x.n('balance')) + cents(by))} : x.m]});
    }
  }

  /// Lista e arkave të hapura në pajisje, pas hapjes ose mbylljes pa internet.
  void tillChanged(J register, String store, String storeName, {required bool open}) => local.patchCached(uid, (p) => p == '/settings/open-registers', (d) => [
        for (final r in d as List) if ((r as Map)['id'] != register.s('id')) r,
        if (open) {'id': register.s('id'), 'name': register.s('name'), 'storeId': store, 'store': storeName},
      ]);

  /// Një rresht i ri në listat e ruajtura me periudhë (p.sh. shpenzimet), që të shihet edhe para dërgimit.
  void patchList(String prefix, String date, String store, Object? Function(List<dynamic>) f) => local.patchCached(uid, (p) {
        final q = Uri.parse(p).queryParameters;
        return p.startsWith(prefix) && (q['from'] ?? '').compareTo(date) <= 0 && (q['to'] ?? '9').compareTo(date) >= 0 && const {'', null}.union({store}).contains(q['storeId']);
      }, (d) => f(d as List));

  /// Shton [by] te një fushë numerike e rreshtit me këtë id në listat e ruajtura.
  void patchField(bool Function(String path) which, String id, String field, double by) => local.patchCached(uid, which, (d) => [
        for (final x in d as List) (x as Map)['id'] == id ? {...x, field: euro(cents(((x[field] ?? 0) as num).toDouble()) + cents(by))} : x,
      ]);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(tick());
  }
}

/// Teksti pas një veprimi: i kryer, ose i ruajtur derisa të kthehet interneti.
String said(Object? result, String done) => result == null ? '$done Dërgohet kur të kthehet interneti.' : done;

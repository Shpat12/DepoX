import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'api.dart';
import 'json.dart';
import 'local.dart';
import 'money.dart';
import 'offline.dart';
import 'vault.dart';

/* ── Ndryshimet ──
   Çka ndryshon një veprim te shifrat që shohin të gjithë, pa kosto dhe pa shuma të fshehura:
   s: stoku {pika: {produkti: ndryshimi}}, c: stoku i numëruar {pika: {produkti: sasia}}, d: borxhi {klienti: ndryshimi},
   t: arka {id, shift, at, by, name, store, storeName}, p: çmimi {produkti: çmimi}, n: produkti i ri, k: klienti i ri. */
typedef Change = Map<String, dynamic>;

Map<String, dynamic> _map(Object? v) => (v as Map?)?.cast<String, dynamic>() ?? const {};
double _n(Object? v) => (v as num?)?.toDouble() ?? 0;

/// Vendos ndryshimet mbi një kopje të serverit. Kthen të njëjtin objekt kur nuk ka çka të ndryshojë.
Object? over(String path, Object? data, List<Change> list) {
  if (list.isEmpty || data == null) return data;
  final u = Uri.parse(path), store = u.queryParameters['storeId'] ?? '';
  List<dynamic> products(List<dynamic> l, {required bool counted}) {
    var out = l;
    for (final c in list) {
      final by = _map(_map(c['s'])[store]), set = _map(_map(c['c'])[store]), price = _map(c['p']), fresh = c['n'];
      if (by.isNotEmpty && counted || set.isNotEmpty && counted || price.isNotEmpty) {
        out = [
          for (final p in out)
            switch (_map(p)) {
              final m => () {
                  final id = m['id'], old = price['at'] != null && m['priceAt'] != null && '${m['priceAt']}'.compareTo('${price['at']}') > 0, q = set[id] ?? (by[id] == null ? null : round3(_n(m['qty']) + _n(by[id])));
                  return (q == null || !counted) && (price[id] == null || old) ? m : {...m, if (q != null && counted) 'qty': _n(q), if (price[id] != null && !old) 'salePrice': _n(price[id])};
                }(),
            },
        ];
      }
      if (fresh is Map && !out.any((p) => (p as Map)['id'] == fresh['id'])) out = [...out, {...fresh.cast<String, dynamic>(), 'qty': _n(_map(_map(c['s'])[store])[fresh['id']])}];
    }
    return out;
  }

  List<dynamic> customers(List<dynamic> l) {
    var out = l;
    for (final c in list) {
      final by = _map(c['d']), fresh = c['k'];
      if (fresh is Map && !out.any((x) => (x as Map)['id'] == fresh['id'])) out = [...out, {'balance': 0, ...fresh}];
      if (by.isNotEmpty) out = [for (final x in out) by[(x as Map)['id']] == null ? x : {...x, 'balance': euro(cents(_n(x['balance'])) + cents(_n(by[x['id']])))}];
    }
    return out;
  }

  switch (u.path) {
    case '/products' when data is List:
      return products(data, counted: store.isNotEmpty);
    case '/customers' when data is List:
      return customers(data);
    case '/settings/open-registers' when data is List:
      var out = data;
      for (final t in [for (final c in list) if (c['t'] is Map) _map(c['t'])]) {
        out = [for (final r in out) if ((r as Map)['id'] != t['id']) r, if (t['shift'] != null) {'id': t['id'], 'name': t['name'], 'storeId': t['store'], 'store': t['storeName']}];
      }
      return out;
    case '/pos/catalog' when data is Map:
      final m = data.cast<String, dynamic>();
      return {
        ...m, 'products': products(m['products'] as List? ?? const [], counted: true), 'customers': customers(m['customers'] as List? ?? const []),
        'registers': [
          for (final r in m['registers'] as List? ?? const [])
            [for (final c in list) if (c['t'] is Map && _map(c['t'])['id'] == (r as Map)['id']) _map(c['t'])].fold<Map<String, dynamic>>(_map(r), (r, t) => {...r, 'shiftId': t['shift'], if (t['shift'] != null) ...{'openedAt': t['at'], 'openedBy': t['by']}}),
        ],
      };
  }
  return data;
}

bool _shared(String path) => const ['/products?', '/customers', '/settings/open-registers', '/pos/catalog?'].any((p) => p.endsWith('?') ? path.startsWith(p) : path == p);

/// Ndryshimi i kundërt, kur serveri e refuzon veprimin. Numërimi dhe çmimi nuk kthehen dot: presin serverin.
Change undo(Change c) => {
      if (c['s'] is Map) 's': {for (final e in _map(c['s']).entries) e.key: {for (final x in _map(e.value).entries) x.key: -_n(x.value)}},
      if (c['d'] is Map) 'd': {for (final e in _map(c['d']).entries) e.key: -_n(e.value)},
    };

/// Një pajisje tjetër e të njëjtit market.
class Peer {
  Peer(this.id, this.name);
  final String id;
  String name, address = '';
  int port = 0;
  DateTime? seen;

  /// Deri ku ka marrë nga secila pajisje.
  Map<String, int>? have;
  /// Kompjuterët ndihmojnë të parët; telefoni i tjetrit punon me bateri.
  bool pc = false;
  bool get near => seen != null && DateTime.now().difference(seen!).inSeconds < 25;
}

/// Puna e përbashkët e pajisjeve në rrjetin e marketit, pa server.
///
/// Nuk ka pajisje kryesore: secila e ruan ditarin e të gjithave dhe i flet secilës. Prandaj kur fiket cilado prej tyre,
/// të tjerat vazhdojnë pa ndërrim dhe pa pritje. Te serveri secila dërgon vetëm punën e vet.
class Lan extends ChangeNotifier {
  Lan(this.local, this.api, this.offline) {
    offline
      ..added = _added
      ..finished = _finished
      ..held = _held;
    api
      ..before = _before
      ..over = ((path, data) => _shared(path) ? over(path, data, _pending()) : data);
  }
  final Local local;
  final Api api;
  final Offline offline;
  static const firstPort = 47800, _ports = 4, _version = 1, _batch = 300;

  /// Kur ndryshojnë kopjet në pajisje, faqet e hapura i lexojnë përsëri.
  final changed = ValueNotifier(0);
  final peers = <String, Peer>{};
  String _business = '';
  Uint8List? _key, _previous;
  HttpServer? _server;
  RawDatagramSocket? _radio;
  Timer? _timer;
  int port = 0;

  String get me => local.vault.id;

  /// Kush punon tani këtu; telefonat nuk kanë emër të vetin.
  String user = '';
  String get name => '${Platform.isAndroid || Platform.isIOS || Platform.localHostname.isEmpty || Platform.localHostname == 'localhost' ? 'Telefoni' : Platform.localHostname}${user.isEmpty ? '' : ' ($user)'}';
  bool get running => _server != null;
  List<Peer> get near => [for (final p in peers.values) if (p.near) p]..sort((a, b) => a.name.compareTo(b.name));
  bool get on => !local.flag('lanOff');

  /// Adresa të shkruara me dorë, kur rrjeti nuk lejon kërkimin.
  List<String> get manual => ((local.json('lanManual') as List?) ?? const []).cast<String>();
  set manual(List<String> l) {
    local.setJson('lanManual', l.isEmpty ? null : l);
    _wait.clear();
    unawaited(_round());
  }

  /// Ora e serverit, edhe kur ai nuk arrihet.
  DateTime get _now => api.clockBroken ? api.now.toUtc() : DateTime.now().subtract(Duration(milliseconds: api.skew.value.inMilliseconds != 0 ? api.skew.value.inMilliseconds : int.tryParse(local.get('skew') ?? '') ?? 0)).toUtc();

  /* ── Fillimi dhe mbarimi ── */

  Future<void> start(String business) async {
    if (running && business == _business || business.isEmpty) return;
    await stop();
    if (!on) return;
    _business = business;
    final k = local.json('lanKey:$business');
    if (k is Map) _keys(k);
    // Portat e njohura, dhe kur të gjitha janë të zëna cilado e lirë: të tjerat e mësojnë nga thirrja e parë.
    for (var i = 0; i <= _ports && _server == null; i++) {
      try {
        _server = await HttpServer.bind(InternetAddress.anyIPv4, i == _ports ? 0 : firstPort + i);
        port = _server!.port;
      } on SocketException {
        // Porta e zënë, p.sh. nga një kopje tjetër e programit.
      }
    }
    _server?.listen(_serve, onError: (_) {});
    try {
      _radio = await RawDatagramSocket.bind(InternetAddress.anyIPv4, port == 0 ? 0 : port)..broadcastEnabled = true;
      _radio!.listen((e) {
        if (e == RawSocketEvent.read) _heard(_radio?.receive());
      }, onError: (_) {});
    } on SocketException {
      _radio = null;
    }
    for (final p in (local.json('lanPeers:$business') as List?) ?? const []) {
      _known(J.of(p));
    }
    local.db.execute("delete from lan_events where business_id = ? and served_at is not null and served_at < ?", [business, _now.subtract(const Duration(days: 2)).toIso8601String()]);
    _timer = Timer.periodic(const Duration(seconds: 4), (_) => _round());
    unawaited(_round());
    notifyListeners();
  }

  Future<void> stop() async {
    _timer?.cancel();
    _radio?.close();
    final s = _server;
    _timer = null;
    _radio = null;
    _server = null;
    _key = _previous = null;
    _business = '';
    peers.clear();
    _wait.clear();
    await s?.close(force: true);
  }

  void _keys(Map k) {
    _key = base64Decode('${k['key']}');
    _previous = k['previous'] is String ? base64Decode('${k['previous']}') : null;
  }

  void _known(J p) {
    if (p.s('id') == me) return;
    final x = peers.putIfAbsent(p.s('id'), () => Peer(p.s('id'), p.s('name')))..name = p.s('name');
    if (x.address.isEmpty) x.address = p.ss('addresses').firstOrNull ?? '';
    if (x.port == 0) x.port = p.i('port');
  }

  /// Me server: merret çelësi dhe adresat, dhe tregohet ku është kjo pajisje.
  Future<void> hello() async {
    if (!running) return;
    final own = <String>[
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4))
        for (final a in i.addresses) if (!a.isLoopback && !a.isLinkLocal) a.address,
    ];
    final r = J.of(await api.call('/lan', body: {'deviceId': me, 'addresses': own.take(12).toList(), 'port': port}));
    local
      ..setJson('lanKey:$_business', {'key': r.s('key'), 'previous': r.sn('previous')})
      ..setJson('lanPeers:$_business', [for (final p in r.l('peers')) p.m])
      ..set('skew', '${api.skew.value.inMilliseconds}');
    _keys(r.m);
    r.l('peers').forEach(_known);
  }

  /* ── Ditari ── */

  int _last(String device) => local.db.select('select seq from lan_seen where business_id = ? and device = ?', [_business, device]).firstOrNull?['seq'] as int? ?? 0;
  Map<String, int> get _have => {for (final r in local.db.select('select device, seq from lan_seen where business_id = ?', [_business])) r['device'] as String: r['seq'] as int};
  void _saw(String device, int seq) => local.db.execute('insert into lan_seen (business_id, device, seq) values (?, ?, ?) on conflict (business_id, device) do update set seq = max(seq, excluded.seq)', [_business, device, seq]);

  void _write(Map<String, dynamic> e) => local.db.execute('insert or ignore into lan_events (id, business_id, device, seq, at, served_at, body) values (?, ?, ?, ?, ?, ?, ?)', [e['id'], _business, e['dev'], e['seq'], e['at'], e['served'], jsonEncode(e)]);

  void _log(Map<String, dynamic> e) {
    if (_business.isEmpty) return;
    final seq = _last(me) + 1;
    _write({...e, 'dev': me, 'seq': seq, 'name': name, 'at': _now.toIso8601String()});
    _saw(me, seq);
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 120), _round);
  }

  Timer? _soon;

  /// Ndryshimet që serveri ende nuk i ka, sipas kohës: të pajisjeve të tjera, dhe të vetat që presin në radhë.
  List<Change> _pending() => [for (final r in local.db.select('select body, at from lan_events where business_id = ? and served_at is null order by at, seq', [_business])) if (jsonDecode(r['body'] as String) case {'change': final Map c}) _still(c.cast<String, dynamic>(), r['at'] as String, served: true)];

  /// Çmimi, numërimi dhe gjendja e arkës vlejnë vetëm nëse askush nuk i vendosi përsëri më vonë: ngjarja e një pajisjeje
  /// që ishte e fikur arrin pas atyre që kanë ndodhur pas saj. Numërimit i shtohet ajo që lëvizi pas tij.
  /// [served]: ngjarjet që presin vendosen veçmas pas kësaj, prandaj numërimit i shtohen vetëm ato që i ka serveri.
  Change _still(Change c, String at, {bool served = false}) {
    final later = [for (final r in local.db.select('select body, served_at from lan_events where business_id = ? and at > ? order by at, seq', [_business, at])) if (jsonDecode(r['body'] as String) case {'change': final Map x}) {...x.cast<String, dynamic>(), if (served && r['served_at'] == null) 'later': true}], out = {...c};
    if (later.isEmpty) return c['p'] is Map ? {...c, 'p': {'at': at, ..._map(c['p'])}} : c;
    // Çka u shit para një numërimi është përfshirë në të.
    if (c['s'] is Map) out['s'] = {for (final s in _map(c['s']).entries) s.key: {for (final e in _map(s.value).entries) if (!later.any((x) => _map(_map(x['c'])[s.key]).containsKey(e.key))) e.key: e.value}};
    if (c['n'] is Map && !served) {
      // Shitja e produktit të ri mund të ketë arritur nga një pajisje tjetër para vetë produktit.
      final id = '${_map(c['n'])['id']}', stock = {for (final s in _map(out['s']).entries) s.key: {..._map(s.value)}};
      for (final x in later) {
        for (final s in _map(x['s']).entries) {
          if (_map(s.value)[id] case final num q) (stock[s.key] ??= {})[id] = round3(_n(stock[s.key]![id]) + q);
        }
      }
      out['s'] = stock;
    }
    if (c['p'] is Map) out['p'] = {'at': at, for (final e in _map(c['p']).entries) if (!later.any((x) => _map(x['p']).containsKey(e.key))) e.key: e.value};
    if (c['t'] is Map && later.any((x) => x['t'] is Map && _map(x['t'])['id'] == _map(c['t'])['id'])) out.remove('t');
    if (c['c'] is Map) {
      out['c'] = {
        for (final s in _map(c['c']).entries)
          s.key: {
            for (final e in _map(s.value).entries)
              if (!later.any((x) => _map(_map(x['c'])[s.key]).containsKey(e.key))) e.key: later.fold<double>(_n(e.value), (a, x) => x['later'] == true ? a : round3(a + _n(_map(_map(x['s'])[s.key])[e.key]))),
          },
      };
    }
    return out;
  }
  Set<String> _foreign() => {for (final r in local.db.select('select id from lan_events where business_id = ? and device <> ? and served_at is null', [_business, me])) r['id'] as String};

  /// Kjo pajisje bëri një veprim. [served]: serveri e mori menjëherë.
  void _added(QueueItem i, Change change, {required bool served}) {
    if (i.businessId != _business) return;
    _log({
      'id': i.id, 'kind': i.kind, 'title': i.title, 'user': i.userName, if (change.isNotEmpty) 'change': change, if (served) 'served': _now.toIso8601String(),
      // Puna e arkës mund të dërgohet edhe nga një pajisje tjetër, nëse kjo prishet para se ta dërgojë.
      if (!served && (i.till || i.kind == 'new')) 'job': {'id': i.id, 'business_id': i.businessId, 'user_id': i.userId, 'user_name': i.userName, 'kind': i.kind, 'title': i.title, 'path': i.path, 'payload': jsonEncode({...i.payload}..remove('costPrice')), 'total': i.total, 'created_at': i.createdAt},
    });
  }

  /// Serveri e mori ose e refuzoi një veprim. [now]: turni iu bashkua një turni tjetër.
  void _finished(String id, {bool refused = false, String? now}) {
    if (_business.isEmpty) return;
    _log({'id': const Uuid().v4(), 'kind': 'done', 'ref': id, 'served': _now.toIso8601String(), if (refused) 'refused': true, 'now': ?now});
    local.db.execute('update lan_events set served_at = ? where id = ?', [_now.toIso8601String(), id]);
  }

  String _logged(String id) => local.db.select('select at from lan_events where id = ?', [id]).firstOrNull?['at'] as String? ?? '';

  /// Veprimi varet nga puna e një pajisjeje tjetër që serveri ende nuk e ka, p.sh. mbyllja e arkës që hapi ajo.
  bool _held(QueueItem i) {
    if (_business.isEmpty) return false;
    final text = '${i.path} ${jsonEncode(i.payload)}';
    // Hapja e arkës pret mbylljen e mëparshme, përndryshe do t'i bashkohej turnit që po mbyllet.
    if (i.kind == 'shift') {
      for (final r in local.db.select('select body from lan_events where business_id = ? and device <> ? and served_at is null and at < ?', [_business, me, _logged(i.id)])) {
        if (jsonDecode(r['body'] as String) case {'change': {'t': final Map t}} when t['id'] == i.payload['registerId']) return true;
      }
    }
    // Shitja e gjen vetë turnin; pret vetëm produktin ose klientin e ri që serveri ende nuk e ka, edhe kur u krijua këtu.
    final ids = i.kind != 'sale' ? _foreign() : {for (final r in local.db.select("select id from lan_events where business_id = ? and served_at is null and body like '%\"kind\":\"new\"%'", [_business])) r['id'] as String};
    return ids.any(text.contains);
  }

  /// Merr ngjarjet e reja të të tjerëve dhe i vendos te kopjet e kësaj pajisjeje.
  ///
  /// [after] është ajo që dërguesi mendoi se kjo pajisje e ka. Nëse gaboi (p.sh. ruteri ia dha adresën e një pajisjeje tjetre),
  /// ngjarjet nuk merren: përndryshe ato që mungojnë mes tyre do të humbnin pa u vërejtur.
  void _take(List<J> events, Map<String, dynamic> after) {
    final gaps = {for (final e in after.entries) if ((e.value as num) > _last(e.key)) e.key};
    events = [for (final e in events) if (!gaps.contains(e.s('dev'))) e];
    final apply = <({Change change, DateTime? served})>[];
    for (final e in events..sort((a, b) => a.i('seq').compareTo(b.i('seq')))) {
      final dev = e.s('dev');
      if (dev == me || dev.isEmpty || e.i('seq') <= _last(dev)) continue;
      local.tx(() {
        _write(e.m);
        _saw(dev, e.i('seq'));
      });
      // Një nga një: secila krahasohet vetëm me ato që janë vendosur tashmë.
      if (e.s('kind') == 'done') {
        final old = local.db.select('select body, served_at from lan_events where id = ?', [e.s('ref')]).firstOrNull;
        local.db.execute('update lan_events set served_at = coalesce(served_at, ?) where id = ?', [e.s('served'), e.s('ref')]);
        if (e.b('refused') && old != null && old['served_at'] == null) {
          if (jsonDecode(old['body'] as String) case {'change': final Map c}) apply.add((change: undo(c.cast()), served: null));
        }
        if (e.sn('now') case final now?) offline.rename(e.s('ref'), now);
      } else if (e.has('change')) {
        // Ndërkohë «done» mund të ketë ardhur para ngjarjes, përmes një pajisjeje tjetër.
        apply.add((change: _still(_map(e.m['change']), e.s('at')), served: DateTime.tryParse(e.s('served'))));
      }
    }
    _apply(apply);
  }

  /// Një ndryshim i bërë këtu pa server: vendoset te kopjet e kësaj pajisjeje dhe shkon te të tjerat.
  void own(Change c) {
    for (final e in c.entries) {
      offline.note(e.key, _map(e.value));
    }
    _apply([(change: c, served: null)]);
  }

  void _apply(List<({Change change, DateTime? served})> list) {
    if (list.isEmpty) return;
    // Çka e ka marrë serveri vendoset vetëm mbi kopjet që janë më të vjetra se marrja.
    List<Change> since(DateTime? at) => [for (final x in list) if (x.served == null || at == null || x.served!.isAfter(at)) x.change];
    final skew = api.skew.value;
    local.tx(() {
      for (final r in local.db.select('select user_id, path, v, at from cache')) {
        final path = r['path'] as String;
        if (!_shared(path)) continue;
        final before = jsonDecode(r['v'] as String), after = over(path, before, since(DateTime.parse(r['at'] as String).subtract(skew)));
        if (!identical(before, after)) local.db.execute('update cache set v = ? where user_id = ? and path = ?', [jsonEncode(after), r['user_id'], path]);
      }
      for (final r in local.db.select('select c.store_id, c.v, a.at from catalog c left join catalog_at a on a.store_id = c.store_id')) {
        final before = jsonDecode(r['v'] as String), at = r['at'] == null ? null : DateTime.parse(r['at'] as String).subtract(skew), l = since(at);
        if (l.isNotEmpty) local.db.execute('update catalog set v = ? where store_id = ?', [jsonEncode(over('/pos/catalog?storeId=${r['store_id']}', before, l)), r['store_id']]);
      }
    });
    changed.value++;
    // Me server faqet i marrin vetë shifrat e tij; pa të, lexohen kopjet e sapo ndryshuara.
    if (!api.online.value) offline.sent.value++;
  }

  /// Para se të merret një kopje e re: cilat ngjarje i ka tashmë serveri, që të mos numërohen dy herë.
  Future<void> _before(String path) async {
    if (_business.isEmpty || !_shared(path)) return;
    final ids = [for (final r in local.db.select('select id from lan_events where business_id = ? and served_at is null', [_business])) r['id'] as String];
    if (ids.isEmpty) return;
    for (var i = 0; i < ids.length; i += 2500) {
      try {
        final known = await api.call('/lan/known', body: {'ids': ids.sublist(i, i + 2500 > ids.length ? ids.length : i + 2500)}) as List;
        for (final id in known) {
          local.db.execute('update lan_events set served_at = ? where id = ? and served_at is null', [_now.toIso8601String(), id]);
        }
      } on ApiError {
        return; // server i vjetër
      }
    }
  }

  /* ── Biseda ── */

  Uint8List _seal(Object o, [Uint8List? key]) => Vault.seal(key ?? _key!, utf8.encode(jsonEncode(o)));

  /// Përgjigjja mbyllet me të njëjtin çelës si pyetja: tjetra mund të mos e ketë marrë ende të riun.
  Uint8List? _used;
  J? _openSealed(Uint8List b) {
    for (final k in [_key, _previous]) {
      if (k == null) continue;
      if (Vault.open(k, b) case final t?) {
        _used = k;
        try {
          final d = jsonDecode(utf8.decode(t));
          return d is Map && d['v'] == _version ? J.of(d) : null;
        } on FormatException {
          return null;
        }
      }
    }
    return null;
  }

  Map<String, dynamic> _hail() => {'v': _version, 'dev': me, 'name': name, 'port': port, 'have': _have, 'pc': !(Platform.isAndroid || Platform.isIOS)};

  List<Map<String, dynamic>> _missing(Map<String, int> have) {
    final out = <Map<String, dynamic>>[];
    for (final d in _have.keys) {
      final l = local.db.select('select body, served_at from lan_events where business_id = ? and device = ? and seq > ? order by seq limit ?', [_business, d, have[d] ?? 0, _batch - out.length]);
      out.addAll([for (final r in l) {...jsonDecode(r['body'] as String) as Map<String, dynamic>, 'served': ?r['served_at']}]);
      if (out.length >= _batch) break;
    }
    return out;
  }

  Peer? _met(J m, String address) {
    if (m.s('dev').isEmpty || m.s('dev') == me) return null;
    final p = peers.putIfAbsent(m.s('dev'), () => Peer(m.s('dev'), m.s('name')));
    final was = p.near;
    // Adresa tani i takon kësaj pajisjeje; ajo që e kishte më parë do të gjendet përsëri.
    for (final o in peers.values) {
      if (o != p && o.address == address && o.port == m.i('port')) o.address = '';
    }
    p
      ..name = m.s('name')
      ..address = address
      ..port = m.i('port')
      ..seen = DateTime.now();
    if (m.has('pc')) p.pc = m.b('pc');
    if (m.has('have')) p.have = {for (final e in m.j('have').m.entries) e.key: (e.value as num).toInt()};
    if (!was) notifyListeners();
    return p;
  }

  int _busy = 0;
  Future<void> _serve(HttpRequest q) async {
    try {
      // Kush nuk e ka çelësin nuk merr asnjë përgjigje që tregon çka është ky program.
      if (_key == null || q.method != 'POST' || q.contentLength > 4 << 20 || _busy > 12) return;
      _busy++;
      try {
        final b = BytesBuilder(copy: false);
        await for (final part in q.timeout(const Duration(seconds: 5))) {
          b.add(part);
          if (b.length > 4 << 20) return;
        }
        final m = _openSealed(b.takeBytes());
        final key = _used, p = m == null ? null : _met(m, q.connectionInfo!.remoteAddress.address);
        if (p == null) return;
        if (m!.has('read')) {
          Map<String, dynamic>? page;
          try {
            page = await reader?.call(base64Decode(m.s('read')));
          } catch (_) {
            // Fotoja ose modeli: kërkuesi provon dikë tjetër.
          }
          q.response.add(_seal({..._hail(), 'page': ?page}, key));
          return;
        }
        _take(m.l('events'), _map(m.m['after']));
        q.response.add(_seal({..._hail(), 'after': p.have ?? const {}, 'events': _missing(p.have ?? const {})}, key));
      } finally {
        _busy--;
      }
    } catch (_) {
      // Lidhja u ndërpre: provohet përsëri herën tjetër.
    } finally {
      unawaited(q.response.close().catchError((_) {}));
    }
  }

  @visibleForTesting
  final http = HttpClient()
    ..connectionTimeout = const Duration(milliseconds: 1500)
    ..findProxy = (_) => 'DIRECT';

  Future<bool> _talk(String address, int port) async => await _speak(address, port, _key) || _previous != null && await _speak(address, port, _previous);

  Future<bool> _speak(String address, int port, Uint8List? key) async {
    for (var round = 0; round < 30; round++) {
      if (_key == null || key == null) return false;
      final known = peers.values.where((p) => p.address == address && p.port == port).firstOrNull?.have;
      final give = known == null ? const <Map<String, dynamic>>[] : _missing(known);
      final q = await http.post(address, port, '/').timeout(const Duration(seconds: 2));
      final body = _seal({..._hail(), 'after': known ?? const {}, 'events': give}, key);
      q.contentLength = body.length;
      q.add(body);
      final r = await q.close().timeout(const Duration(seconds: 6)), b = BytesBuilder(copy: false);
      await for (final part in r.timeout(const Duration(seconds: 6))) {
        b.add(part);
        if (b.length > 8 << 20) return false;
      }
      final m = _openSealed(b.takeBytes()), p = m == null ? null : _met(m, address);
      if (p == null) return false;
      final got = m!.l('events');
      _take(got, _map(m.m['after']));
      if (got.length < _batch && _missing(p.have ?? const {}).isEmpty) return true;
    }
    return true;
  }

  /* ── Leximi i faturës për një pajisje që nuk mundet vetë ── */

  /// Lexon një foto; null kur kjo pajisje është e zënë ose s'ka memorie.
  Future<Map<String, dynamic>?> Function(Uint8List photo)? reader;

  List<Peer> get helpers => [for (final p in near) if (p.address.isNotEmpty) p]..sort((a, b) => a.pc == b.pc ? 0 : a.pc ? -1 : 1);

  Future<Map<String, dynamic>?> askRead(Peer p, Uint8List photo) async {
    if (_key == null) return null;
    try {
      final q = await http.post(p.address, p.port, '/').timeout(const Duration(seconds: 2)), body = _seal({..._hail(), 'read': base64Encode(photo)});
      q.contentLength = body.length;
      q.add(body);
      final r = await q.close().timeout(const Duration(seconds: 90)), b = BytesBuilder(copy: false);
      await for (final part in r.timeout(const Duration(seconds: 10))) {
        b.add(part);
        if (b.length > 12 << 20) return null;
      }
      final m = _openSealed(b.takeBytes());
      return m != null && m.s('dev') == p.id && m.m['page'] is Map ? _map(m.m['page']) : null;
    } catch (_) {
      return null;
    }
  }

  /// Adresat që nuk përgjigjen provohen gjithnjë më rrallë.
  final _wait = <String, (DateTime, int)>{};
  bool _rounding = false, _again = false;
  Future<void> _round() async {
    if (!running || _key == null) return;
    if (_rounding) {
      _again = true;
      return;
    }
    _rounding = true;
    try {
      _beacon();
      final to = <String>{
        for (final p in peers.values) if (p.address.isNotEmpty && p.port > 0) '${p.address}:${p.port}',
        for (final m in manual) m.contains(':') ? m : '$m:$firstPort',
      };
      final before = near.length;
      await Future.wait([
        for (final a in to)
          if (_wait[a] == null || DateTime.now().isAfter(_wait[a]!.$1))
            () async {
              final i = a.lastIndexOf(':');
              var ok = false;
              try {
                ok = await _talk(a.substring(0, i), int.parse(a.substring(i + 1)));
              } catch (_) {}
              final n = (_wait[a]?.$2 ?? 0) + 1;
              ok ? _wait.remove(a) : _wait[a] = (DateTime.now().add(Duration(seconds: (4 * n).clamp(4, 60))), n);
            }(),
      ]);
      if (near.length != before) notifyListeners();
    } finally {
      _rounding = false;
      if (_again) {
        _again = false;
        unawaited(_round());
      }
    }
  }

  DateTime _called = DateTime(2000);
  Future<void> _beacon() async {
    if (_radio == null || DateTime.now().difference(_called).inSeconds < 10) return;
    _called = DateTime.now();
    final b = _seal({'v': _version, 'dev': me, 'name': name, 'port': port}), to = <String>{'255.255.255.255'};
    try {
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in i.addresses) {
          if (!a.isLoopback) to.add(a.address.replaceFirst(RegExp(r'\d+$'), '255'));
        }
      }
      for (final a in to) {
        for (var p = firstPort; p < firstPort + _ports; p++) {
          _radio?.send(b, InternetAddress(a), p);
        }
      }
    } on Exception {
      // Pa rrjet, ose telefoni nuk e lejon: mbeten adresat e njohura.
    }
  }

  void _heard(Datagram? d) {
    if (d == null || d.data.length > 2000 || _key == null) return;
    final m = _openSealed(d.data);
    if (m == null) return;
    final known = peers[m.s('dev')]?.near ?? false;
    if (_met(m, d.address.address) != null && !known) {
      _wait.remove('${d.address.address}:${m.i('port')}');
      unawaited(_round());
    }
  }

  /* ── Pajisja që u prish ── */

  /// Puna e arkës e pajisjeve të tjera që serveri ende nuk e ka: pajisja → (emri, veprimet, kur u pa).
  List<({String id, String name, List<Map<String, Object?>> jobs, bool near})> stranded() {
    final by = <String, List<Map<String, Object?>>>{}, names = <String, String>{}, mine = {for (final i in offline.queued) i};
    for (final r in local.db.select('select device, body from lan_events where business_id = ? and device <> ? and served_at is null order by at, seq', [_business, me])) {
      final d = jsonDecode(r['body'] as String) as Map;
      names[r['device'] as String] = '${d['name']}';
      if (d['job'] case final Map j) if (!mine.contains(j['id'])) (by[r['device'] as String] ??= []).add(j.cast());
    }
    return [for (final e in by.entries) (id: e.key, name: peers[e.key]?.name ?? names[e.key]!, jobs: e.value, near: peers[e.key]?.near ?? false)];
  }

  /// Merr përsipër punën e një pajisjeje që nuk kthehet. Nëse ajo ndizet më vonë, serveri i njeh të njëjtat veprime.
  int adopt(String device) {
    final l = stranded().where((s) => s.id == device).firstOrNull;
    if (l == null) return 0;
    // Produktin e ri e dërgon kush e merr përsipër; puna e arkës mban emrin e arkëtarit.
    final n = local.restoreQueue([for (final j in l.jobs) j['kind'] == 'new' ? {...j, 'user_id': ''} : j]);
    offline.reload();
    return n;
  }
}

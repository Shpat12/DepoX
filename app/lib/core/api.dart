import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http_parser/http_parser.dart';

import 'local.dart';

/// Versioni i API-t që njeh ky aplikacion. Serveri tregon të vetin te /api/info.
const kApi = 1;

/// Aftësitë që i duhen këtij aplikacioni nga serveri (raporti vjetor, dy hapat, veprimet pa internet, fiskalizimi, email-i).
const kLevel = 10;

/// Rrjeti mungon ose serveri nuk u përgjigj: veprimi mund të ruhet dhe të dërgohet më vonë.
class NetworkError implements Exception {
  const NetworkError();
  @override
  String toString() => 'Nuk ka lidhje me serverin.';
}

class ApiError implements Exception {
  const ApiError(this.status, this.code, this.message);
  final int status;
  final String code, message;
  @override
  String toString() => message;
}

/// Gabim me tekst për përdoruesin.
class Fail implements Exception {
  const Fail(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Serveri në rrjetin lokal ka certifikatë të vetën; përdoruesi duhet ta pranojë një herë.
class NeedsTrust implements Exception {
  const NeedsTrust(this.pem, this.fingerprint);
  final String pem, fingerprint;
}

class Api {
  Api(this.local) {
    base = local.get('server') ?? '';
    token = local.get('token');
    _client = _make(local.get('ca'));
    // Fillohet nga adresa që punoi e fundit.
    if (ways.where((w) => w.url == local.get('way')).firstOrNull case final w?) _take(w);
  }
  final Local local;
  final online = ValueNotifier(true);

  /// Sa ndryshon ora e pajisjes nga ajo e serverit.
  final skew = ValueNotifier(Duration.zero);

  /// Koha e fundit që dihet se ka kaluar, dhe sa ka kaluar prej nisjes së programit. Ora e pajisjes mund të kthehet mbrapa, kjo jo.
  late DateTime? _known = DateTime.tryParse(local.get('clock') ?? '');
  final _since = Stopwatch()..start();

  /// Ora e pajisjes tregon më pak se koha që ka kaluar tashmë. Një orë ndryshim lejohet.
  bool get clockBroken {
    final k = _known;
    if (k == null || skew.value != Duration.zero) return false;
    final by = int.tryParse(local.get('skew') ?? '') ?? 0, raw = DateTime.now(), least = k.add(_since.elapsed).subtract(const Duration(hours: 1));
    return raw.isBefore(least) && raw.subtract(Duration(milliseconds: by)).isBefore(least);
  }

  /// Shënohet çdo pak minuta, vetëm kur ora duket e rregullt.
  void markClock() {
    if (clockBroken) return;
    final t = now;
    _since.reset();
    local.set('clock', (_known = t).toUtc().toIso8601String());
  }

  /// Ora e serverit, edhe pa internet: dallimi i fundit i njohur ruhet. Nën tri sekonda është vetëm vonesë e rrjetit.
  DateTime get now {
    final by = skew.value.inMilliseconds != 0 ? skew.value.inMilliseconds : int.tryParse(local.get('skew') ?? '') ?? 0;
    final raw = DateTime.now(), t = by.abs() < 3000 ? raw : raw.subtract(Duration(milliseconds: by));
    // Bateria e kompjuterit mbaroi dhe ora u kthye mbrapa (p.sh. në vitin 2000): vazhdohet nga koha e fundit e njohur.
    if (clockBroken) return _known!.add(_since.elapsed);
    // Ora u ndreq me dorë pasi dallimi i vjetër ishte me ditë ose vite: vlen ajo më afër kohës së fundit të njohur.
    if (skew.value == Duration.zero && by.abs() > 86400000 && raw.isBefore(t) && !raw.isBefore(_known?.subtract(const Duration(hours: 1)) ?? t)) return raw;
    return t;
  }

  String base = '';
  String? token;

  /// Puna në rrjetin lokal: çka bën para se të merret një kopje e re, dhe çka i shton asaj.
  Future<void> Function(String path)? before;
  Object? Function(String path, Object? data)? over;

  /// Përdoruesi i kyçur: kopjet e faqeve ruhen veçmas për secilin.
  String user = '';
  late http.Client _client;
  void Function() onUnauthorized = () {};

  /// Kyçja me dy hapa u bë e detyrueshme ndërkohë.
  void Function() onTwoStep = () {};

  /* ── Dy adresat e serverit ── */

  /// E para është adresa në rrjetin e marketit: atje punohet edhe kur bie interneti.
  List<({String url, String? ca, bool lan})> get ways {
    final main = local.get('server'), lan = local.json('lan'), wan = local.get('wan');
    return [
      if (lan is Map) (url: '${lan['url']}', ca: lan['ca'] as String?, lan: true),
      if (main != null) (url: main, ca: local.get('ca'), lan: false),
      if (wan != null && wan != main) (url: wan, ca: null, lan: false),
    ];
  }

  void _take(({String url, String? ca, bool lan}) w) {
    base = w.url;
    _client = _clients[w.url] ??= _make(w.ca, only: w.lan);
    local.set('way', w.url);
  }

  final _clients = <String, http.Client>{};

  /// A flet pajisja me serverin brenda rrjetit të marketit?
  bool get inside => switch (local.json('lan')) { final Map l => l['url'] == base, _ => false };

  Future<bool> _answers(({String url, String? ca, bool lan}) w, Duration limit) async {
    try {
      final r = await (_clients[w.url] ??= _make(w.ca, only: w.lan)).get(Uri.parse('${w.url}/api/info')).timeout(limit);
      final d = r.statusCode == 200 ? jsonDecode(r.body) : null;
      return d is Map && d['app'] == 'marketetos';
    } catch (_) {
      return false;
    }
  }

  Future<bool>? _looking;

  /// Gjen një adresë tjetër që përgjigjet.
  Future<bool> _other(String dead) => _looking ??= () async {
        final all = [for (final w in ways) if (w.url != dead) w];
        final ok = await Future.wait([for (final w in all) _answers(w, Duration(milliseconds: w.lan ? 1500 : 5000))]);
        final i = ok.indexOf(true);
        if (i >= 0 && base == dead) _take(all[i]);
        return i >= 0;
      }().whenComplete(() => _looking = null);

  /// Kthehet te rrjeti lokal sapo ai të jetë aty.
  Future<void> prefer() async {
    final w = ways.where((w) => w.lan).firstOrNull;
    if (w != null && base != w.url && await _answers(w, const Duration(milliseconds: 1500))) _take(w);
  }

  /// Merr nga serveri adresat e tij. Vjen përmes lidhjes së besuar, prandaj certifikata lokale nuk kërkon konfirmim.
  Future<void> learn() async {
    final d = await call('/addresses');
    if (d is! Map) return;
    final main = local.get('server'), lan = d['local'] is String && d['authority'] is String ? 'https://${d['local']}' : null, wan = d['public'] is String ? 'https://${d['public']}' : null;
    final before = local.get('lan');
    local
      ..setJson('lan', lan == null || lan == main ? null : {'url': lan, 'ca': d['authority']})
      ..set('wan', wan == main ? null : wan);
    if (before != local.get('lan')) _clients.remove(lan);
    if (!ways.any((w) => w.url == base)) _take(ways.first);
    await prefer();
  }

  /// [only]: pranohet vetëm kjo certifikatë, jo edhe ato të sistemit.
  static http.Client _make(String? ca, {bool only = false}) {
    final ctx = SecurityContext(withTrustedRoots: !only);
    if (ca != null) ctx.setTrustedCertificatesBytes(utf8.encode(ca));
    final c = HttpClient(context: ctx)..connectionTimeout = Duration(seconds: only ? 2 : 6);
    // Brenda rrjetit lidhja është e drejtpërdrejtë, edhe kur kompjuteri ka proxy për internetin.
    if (only) c.findProxy = (_) => 'DIRECT';
    return IOClient(c);
  }

  static bool _loopback(String host) => const {'localhost', '127.0.0.1', '10.0.2.2'}.contains(host);

  /// Adresat që provohen për atë që shkroi përdoruesi. Pa HTTPS lejohet vetëm brenda vetë kompjuterit.
  static List<Uri> candidates(String input) {
    var t = input.trim().replaceFirst(RegExp(r'/+$'), '');
    if (t.isEmpty) throw const Fail('Shkruani adresën e serverit.');
    final explicit = RegExp(r'^https?://', caseSensitive: false).hasMatch(t);
    final u = Uri.tryParse(explicit ? t : 'https://$t');
    if (u == null || u.host.isEmpty || u.userInfo.isNotEmpty) throw const Fail('Adresa nuk është e vlefshme.');
    final root = Uri(scheme: u.scheme, host: u.host, port: u.hasPort ? u.port : null);
    if (root.scheme == 'http' && !_loopback(root.host)) throw const Fail('Lidhja pa HTTPS nuk lejohet, sepse fjalëkalimet do të lexoheshin nga rrjeti. Shkruani adresën pa «http://».');
    return [if (!explicit && _loopback(root.host)) root.replace(scheme: 'http'), root];
  }

  /// Serveri i ri pret ende të krijohet Super Admin-i.
  bool setup = false;

  /// Kontrollon adresën dhe e ruan. Hedh [NeedsTrust] kur serveri lokal ka certifikatë të vetën.
  Future<void> connect(String input, {String? trust}) async {
    final list = candidates(input);
    Object last = const NetworkError();
    Uri? untrusted;
    for (final u in list) {
      final c = _make(trust);
      try {
        // Ridrejtimi nuk ndiqet: adresa e ruajtur duhet të jetë ajo që përgjigjet vetë.
        final r = await c.send(http.Request('GET', u.replace(path: '/api/info'))..followRedirects = false).then(http.Response.fromStream).timeout(const Duration(seconds: 8));
        Object? d;
        try {
          d = jsonDecode(r.body);
        } on FormatException {
          d = null;
        }
        if (r.statusCode != 200 || d is! Map || d['app'] != 'marketetos') throw const Fail('Në këtë adresë nuk ka server MarketetOS.');
        if ((d['api'] as num) > kApi) throw const Fail('Serveri është më i ri. Instaloni versionin e fundit të aplikacionit.');
        if (((d['level'] as num?) ?? 1) < kLevel) throw const Fail('Serveri është më i vjetër se aplikacioni. Përditësoni fillimisht serverin.');
        setup = d['setup'] == true;
        base = '$u';
        local.set('server', base);
        local.set('ca', trust);
        for (final k in ['lan', 'wan', 'way']) {
          local.set(k, null);
        }
        _clients.clear();
        _client.close();
        _client = _make(trust);
        online.value = true;
        return;
      } on HandshakeException {
        untrusted ??= u;
      } on Fail catch (e) {
        last = e;
      } catch (_) {
        if (last is! Fail) last = const NetworkError();
      } finally {
        c.close();
      }
    }
    if (untrusted != null) throw trust != null ? const Fail('Certifikata e serverit nuk përputhet me adresën e shkruar.') : await _authority(untrusted);
    throw last is NetworkError ? const Fail('Serveri nuk u gjet. Kontrolloni adresën dhe lidhjen me rrjetin.') : last;
  }

  Future<Object> _authority(Uri u) async {
    const bad = Fail('Certifikata e serverit nuk është e besueshme.');
    final c = _make(null);
    try {
      final r = await c.get(Uri(scheme: 'http', host: u.host, path: '/ca.crt')).timeout(const Duration(seconds: 6));
      if (r.statusCode != 200 || !r.body.contains('BEGIN CERTIFICATE')) return bad;
      return NeedsTrust(r.body, '${sha256.convert(r.bodyBytes)}');
    } catch (_) {
      return bad;
    } finally {
      c.close();
    }
  }

  void forget() {
    base = '';
    _clients.clear();
    for (final k in ['server', 'ca', 'lan', 'wan', 'way']) {
      local.set(k, null);
    }
  }

  void setToken(String? t) {
    token = t;
    local.set('token', t);
  }

  /// [again]: kërkesa mund të dërgohet edhe te adresa tjetër pa rrezik që të kryhet dy herë.
  Future<http.Response> _send(http.BaseRequest Function(String base) make, Duration limit, {String? as, bool again = false}) async {
    final sent = as ?? token, from = base;
    // Kufiri vlen për të gjithë kërkesën, edhe për pritjen e përgjigjes së parë: Wi-Fi pa internet mund të heshtë pa u shkëputur.
    Future<http.Response> go() {
      final q = make(base);
      if (sent != null) q.headers['Authorization'] = 'Bearer $sent';
      return _client.send(q).then(http.Response.fromStream).timeout(limit);
    }

    http.Response r;
    try {
      r = await go();
    } catch (_) {
      final found = ways.length > 1 && await _other(from);
      if (!found || !again) {
        online.value = found;
        throw const NetworkError();
      }
      try {
        r = await go();
      } catch (_) {
        online.value = false;
        throw const NetworkError();
      }
    }
    // 520 e lart: Cloudflare përgjigjet vetë kur serveri ose tuneli pas tij nuk punon.
    // 407, 511: një ndërmjetës i rrjetit kërkon hyrje.
    if (const {407, 502, 503, 504, 511}.contains(r.statusCode) || r.statusCode >= 520) {
      online.value = ways.length > 1 && await _other(from);
      throw const NetworkError();
    }
    online.value = true;
    try {
      if (r.headers['date'] case final s?) {
        skew.value = DateTime.now().difference(HttpDate.parse(s));
        final now = skew.value.inMilliseconds;
        if ((now - (int.tryParse(local.get('skew') ?? '') ?? 0)).abs() > 2000) local.set('skew', '$now');
      }
    } on Exception {
      // Pa orë nga serveri: krahasohet herën tjetër.
    }
    if (r.statusCode >= 400) {
      Object? d;
      try {
        d = jsonDecode(utf8.decode(r.bodyBytes));
      } catch (_) {
        d = null;
      }
      final m = d is Map ? d : const {};
      final code = '${m['code'] ?? 'error'}';
      // Një përgjigje e vonuar e sesionit të vjetër nuk duhet ta nxjerrë përdoruesin e ri.
      if (r.statusCode == 401 && code == 'unauthorized' && sent == token) onUnauthorized();
      if (code == 'two_step_required' && sent == token) onTwoStep();
      throw ApiError(r.statusCode, code, '${m['message'] ?? 'Ndodhi një gabim.'}');
    }
    return r;
  }

  /// [key] e bën veprimin të pandashëm: i njëjti çelës nuk kryhet dy herë. [at] është koha kur ndodhi, për veprimet pa internet.
  Future<dynamic> call(String path, {String? method, Object? body, String? key, String? at, String? as}) async {
    final how = method ?? (body == null ? 'GET' : 'POST'), sending = body == null ? null : jsonEncode(body);
    http.Request make(String base) {
      final q = http.Request(how, Uri.parse('$base/api$path'));
      if (sending != null) {
        q.headers['Content-Type'] = 'application/json';
        q.body = sending;
      }
      if (key != null) q.headers['Idempotency-Key'] = key;
      if (at != null) q.headers['Happened-At'] = at;
      return q;
    }

    final who = user;
    if (how == 'GET') await before?.call(path);
    // Një raport i gjatë nuk është mungesë interneti.
    final r = await _send(make, Duration(seconds: path.startsWith('/products/import') ? 180 : path.startsWith('/reports') ? 60 : 12), as: as, again: how == 'GET' || key != null || path == '/sales' || path == '/shifts/open');
    if (r.bodyBytes.isEmpty) return null;
    String text;
    Object? data;
    try {
      data = jsonDecode(text = utf8.decode(r.bodyBytes));
    } on FormatException {
      // Përgjigjet dikush tjetër, p.sh. faqja e hyrjes e një Wi-Fi-je: serveri ynë nuk u arrit.
      online.value = false;
      throw const NetworkError();
    }
    if (how == 'GET') {
      final more = over?.call(path, data);
      if (more != null && !identical(more, data)) text = jsonEncode(data = more);
    }
    if (how == 'GET' && who.isNotEmpty && who == user && !_live(path)) local.setCached(who, path, text);
    return data;
  }

  static bool _live(String path) => const ['/auth', '/pos/catalog', '/alerts', '/admin', '/sales/recent', '/fiscal/waiting'].any(path.startsWith);

  /// Leximi i një faqeje: nga serveri, ose pa lidhje nga kopja e ruajtur. [at] tregon kohën e kopjes.
  Future<({dynamic data, DateTime? at})> read(String path) async {
    ({Object? data, DateTime at})? saved() => user.isEmpty ? null : local.cached(user, path);
    // Kur dihet që s'ka lidhje, kopja jepet menjëherë pa e pritur rrjetin.
    if (!online.value) {
      if (saved() case final s?) return (data: s.data, at: s.at);
    }
    try {
      return (data: await call(path), at: null);
    } on NetworkError {
      if (saved() case final s?) return (data: s.data, at: s.at);
      rethrow;
    }
  }

  Future<void> upload(String path, String name, Uint8List bytes, {String? as}) async {
    if (bytes.length > 5500000) throw const Fail('Skedari është më i madh se 5 MB.');
    final type = switch (name.toLowerCase().split('.').last) {
      'jpg' || 'jpeg' => MediaType('image', 'jpeg'),
      'png' => MediaType('image', 'png'),
      'webp' => MediaType('image', 'webp'),
      'pdf' => MediaType('application', 'pdf'),
      _ => throw const Fail('Lejohen vetëm foto (JPG, PNG, WEBP) ose PDF.'),
    };
    await _send((base) => http.MultipartRequest('POST', Uri.parse('$base/api$path'))..files.add(http.MultipartFile.fromBytes('file', bytes, filename: name, contentType: type)), const Duration(seconds: 60), as: as);
  }

  /// Dërgon një foto JPG dhe pret përgjigjen. Serveri lexon një nga një, prandaj pritja mund të jetë e gjatë.
  Future<dynamic> photo(String path, Uint8List jpg) async {
    final r = await _send((base) => http.MultipartRequest('POST', Uri.parse('$base/api$path'))..files.add(http.MultipartFile.fromBytes('file', jpg, filename: 'fatura.jpg', contentType: MediaType('image', 'jpeg'))), const Duration(seconds: 120), again: true);
    return jsonDecode(utf8.decode(r.bodyBytes));
  }

  Future<Uint8List> download(String path, {Duration limit = const Duration(seconds: 60)}) async => (await _send((base) => http.Request('GET', Uri.parse('$base/api$path')), limit, again: true)).bodyBytes;

  /// Dërgon bajtë ashtu siç janë, p.sh. kopjen e një marketi.
  Future<dynamic> send(String path, Uint8List bytes) async {
    final r = await _send((base) => http.Request('POST', Uri.parse('$base/api$path'))
      ..headers['Content-Type'] = 'application/octet-stream'
      ..bodyBytes = bytes, const Duration(minutes: 10));
    return jsonDecode(utf8.decode(r.bodyBytes));
  }
}

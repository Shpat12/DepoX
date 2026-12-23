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
const kLevel = 4;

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
  }
  final Local local;
  final online = ValueNotifier(true);

  /// Sa ndryshon ora e pajisjes nga ajo e serverit.
  final skew = ValueNotifier(Duration.zero);
  String base = '';
  String? token;

  /// Përdoruesi i kyçur: kopjet e faqeve ruhen veçmas për secilin.
  String user = '';
  late http.Client _client;
  void Function() onUnauthorized = () {};

  /// Kyçja me dy hapa u bë e detyrueshme ndërkohë.
  void Function() onTwoStep = () {};

  static http.Client _make(String? ca) {
    final ctx = SecurityContext(withTrustedRoots: true);
    if (ca != null) ctx.setTrustedCertificatesBytes(utf8.encode(ca));
    return IOClient(HttpClient(context: ctx)..connectionTimeout = const Duration(seconds: 6));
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
        final r = await http.Response.fromStream(await c.send(http.Request('GET', u.replace(path: '/api/info'))..followRedirects = false)).timeout(const Duration(seconds: 8));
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
    for (final k in ['server', 'ca']) {
      local.set(k, null);
    }
  }

  void setToken(String? t) {
    token = t;
    local.set('token', t);
  }

  Future<http.Response> _send(http.BaseRequest q, Duration limit, {String? as}) async {
    final sent = as ?? token;
    if (sent != null) q.headers['Authorization'] = 'Bearer $sent';
    final http.Response r;
    try {
      r = await http.Response.fromStream(await _client.send(q)).timeout(limit);
    } catch (_) {
      online.value = false;
      throw const NetworkError();
    }
    // 520 e lart: Cloudflare përgjigjet vetë kur serveri ose tuneli pas tij nuk punon.
    if (const {502, 503, 504}.contains(r.statusCode) || r.statusCode >= 520) {
      online.value = false;
      throw const NetworkError();
    }
    online.value = true;
    try {
      if (r.headers['date'] case final s?) skew.value = DateTime.now().difference(HttpDate.parse(s));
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
    final q = http.Request(method ?? (body == null ? 'GET' : 'POST'), Uri.parse('$base/api$path'));
    if (body != null) {
      q.headers['Content-Type'] = 'application/json';
      q.body = jsonEncode(body);
    }
    if (key != null) q.headers['Idempotency-Key'] = key;
    if (at != null) q.headers['Happened-At'] = at;
    final who = user;
    // Një raport i gjatë nuk është mungesë interneti.
    final r = await _send(q, Duration(seconds: path.startsWith('/products/import') ? 180 : path.startsWith('/reports') ? 60 : 12), as: as);
    if (r.bodyBytes.isEmpty) return null;
    final text = utf8.decode(r.bodyBytes), data = jsonDecode(text);
    if (q.method == 'GET' && who.isNotEmpty && who == user && !_live(path)) local.setCached(who, path, text);
    return data;
  }

  static bool _live(String path) => const ['/auth', '/pos/catalog', '/alerts', '/admin', '/sales/recent'].any(path.startsWith);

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

  Future<void> upload(String path, String name, Uint8List bytes) async {
    if (bytes.length > 5500000) throw const Fail('Skedari është më i madh se 5 MB.');
    final type = switch (name.toLowerCase().split('.').last) {
      'jpg' || 'jpeg' => MediaType('image', 'jpeg'),
      'png' => MediaType('image', 'png'),
      'webp' => MediaType('image', 'webp'),
      'pdf' => MediaType('application', 'pdf'),
      _ => throw const Fail('Lejohen vetëm foto (JPG, PNG, WEBP) ose PDF.'),
    };
    final q = http.MultipartRequest('POST', Uri.parse('$base/api$path'))..files.add(http.MultipartFile.fromBytes('file', bytes, filename: name, contentType: type));
    await _send(q, const Duration(seconds: 60));
  }

  Future<Uint8List> download(String path, {Duration limit = const Duration(seconds: 60)}) async => (await _send(http.Request('GET', Uri.parse('$base/api$path')), limit)).bodyBytes;

  /// Dërgon bajtë ashtu siç janë, p.sh. kopjen e një marketi.
  Future<dynamic> send(String path, Uint8List bytes) async {
    final r = await _send(http.Request('POST', Uri.parse('$base/api$path'))
      ..headers['Content-Type'] = 'application/octet-stream'
      ..bodyBytes = bytes, const Duration(minutes: 10));
    return jsonDecode(utf8.decode(r.bodyBytes));
  }
}

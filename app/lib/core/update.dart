import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'json.dart';
import 'local.dart';

/// Një version i publikuar për këtë pajisje. [level]: niveli që i duhet serverit, si [kLevel].
typedef Release = ({String version, int level, String name, String url, int size, String sha});

/// Krahason 1.10.0 me 1.9.2 si numra, jo si tekst.
int compareVersions(String a, String b) {
  List<int> n(String v) => [for (final x in v.split('+').first.split('.')) int.tryParse(x) ?? 0];
  final x = n(a), y = n(b);
  for (var i = 0; i < 3; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}

/// Përditësimi nga vetë aplikacioni: Windows dhe Android. Instaluesit merren nga faqja publike e projektit te GitHub-i.
///
/// Të dhënat mbeten: instaluesi i ri vendoset mbi të vjetrin. Te Android-i këtë e lejon vetëm i njëjti çelës nënshkrimi.
class Updater extends ChangeNotifier {
  Updater(this.local, this.api);
  final Local local;
  final Api api;

  /// Ku publikohen instaluesit. E para ka vetëm instaluesit, pa kodin; e dyta është ajo e deritanishmja dhe mund të bëhet private:
  /// atëherë thjesht nuk përgjigjet. Skedari pranohet vetëm nga adresa që e shpalli. Provat i zëvendësojnë.
  List<({String list, String files})> sites = const bool.hasEnvironment('UPDATES')
      ? const [(list: String.fromEnvironment('UPDATES'), files: String.fromEnvironment('UPDATE_FILES'))]
      : [for (final r in const ['MarketetOS-shkarkime', 'DepoX']) (list: 'https://api.github.com/repos/Shpat12/$r/releases', files: 'https://github.com/Shpat12/$r/releases/download/')];
  String? platform = Platform.isWindows ? 'windows' : Platform.isAndroid ? 'android' : null;
  Future<String> Function() current = () async => (await PackageInfo.fromPlatform()).version;
  Future<void> Function(File f)? launch;
  static const _android = MethodChannel('marketetos/update');

  bool get supported => platform != null;
  Release? newest;

  /// Shtyrë me «Më vonë»: njoftimi kthehet pas një dite ose me një version tjetër.
  bool get quiet => newest == null || local.get('updateLater') == '${newest!.version}@${_day()}';
  void later() {
    local.set('updateLater', '${newest?.version}@${_day()}');
    notifyListeners();
  }

  String _day() => DateTime.now().toIso8601String().substring(0, 10);
  bool get auto => !local.flag('updateOff');
  set auto(bool v) {
    local.setFlag('updateOff', !v);
    notifyListeners();
  }

  /// Një herë në ditë, në heshtje. Pa internet provohet përsëri pas një ore.
  DateTime? _tried;
  Future<void> daily() async {
    if (!supported || !auto || local.get('updateSeen') == _day() || (_tried != null && DateTime.now().difference(_tried!).inMinutes < 60)) return;
    _tried = DateTime.now();
    try {
      await check();
    } on Fail {
      // Pa internet ose GitHub-i nuk përgjigjet.
    }
  }

  /// Versioni më i ri se ky, ose null.
  Future<Release?> check() async {
    final p = platform;
    if (p == null) return null;
    final now = await current();
    Release? best;
    var heard = false;
    for (final site in sites) {
      final Object? d;
      final c = _client();
      try {
        final r = await _open(c, Uri.parse('${site.list}?per_page=50'));
        if (r.statusCode != 200) throw const HttpException('');
        d = jsonDecode(await utf8.decodeStream(r).timeout(const Duration(seconds: 20)));
      } catch (_) {
        continue;
      } finally {
        c.close(force: true);
      }
      heard = true;
      for (final r in d is List ? J.list(d) : const <J>[]) {
        final v = RegExp('^$p-(\\d+\\.\\d+\\.\\d+)\$').firstMatch(r.s('tag_name'))?[1];
        if (v == null || r.b('draft') || r.b('prerelease') || compareVersions(v, now) <= 0 || best != null && compareVersions(v, best.version) <= 0) continue;
        final name = 'MarketetOS-$v-${p == 'windows' ? 'windows.exe' : 'android.apk'}', a = r.l('assets').where((a) => a.s('name') == name).firstOrNull;
        final sha = RegExp(r'^sha256:([0-9a-f]{64})$').firstMatch(a?.s('digest') ?? '')?[1];
        // Pa shumën e kontrollit ose nga një adresë tjetër nuk instalohet asgjë.
        if (a == null || sha == null || a.s('browser_download_url') != '${site.files}$p-$v/$name') continue;
        best = (version: v, level: int.tryParse(RegExp(r'Niveli i serverit: (\d+)').firstMatch(r.s('body'))?[1] ?? '') ?? 0, name: name, url: a.s('browser_download_url'), size: a.i('size'), sha: sha);
      }
    }
    if (!heard) throw const Fail('Nuk u arrit faqja e versioneve. Kontrolloni internetin dhe provoni përsëri.');
    newest = best;
    local.set('updateSeen', _day());
    notifyListeners();
    return best;
  }

  HttpClient _client() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..userAgent = 'MarketetOS';

  /// Ridrejtimet ndiqen vetëm brenda adresave të sigurta.
  Future<HttpClientResponse> _open(HttpClient c, Uri u) async {
    for (var i = 0; i < 6; i++) {
      final q = await c.getUrl(u);
      q
        ..followRedirects = false
        ..headers.set('Accept', u.path.endsWith('/releases') ? 'application/vnd.github+json' : '*/*');
      final r = await q.close().timeout(const Duration(seconds: 20));
      final to = r.headers.value('location');
      if (r.statusCode < 300 || r.statusCode >= 400 || to == null) return r;
      await r.drain<void>();
      final next = u.resolve(to);
      if (u.scheme == 'https' && next.scheme != 'https') throw const HttpException('');
      u = next;
    }
    throw const HttpException('');
  }

  /// Çka duhet mbaruar para përditësimit; null kur mund të fillohet. Të dhënat ruhen edhe pa këtë, por kështu asgjë nuk varet nga përditësimi.
  String? blocker() {
    int n(String t) => local.db.select('select count(*) as n from $t').first['n'] as int;
    final q = n('queue') + n('files');
    if (q > 0) return 'Kjo pajisje ka $q ${q == 1 ? 'veprim' : 'veprime'} pa dërguar te serveri. Lidheni me serverin dhe prisni derisa të dërgohen.';
    for (final r in local.db.select('select store_id, v from catalog')) {
      final id = local.get('register:${r['store_id']}');
      for (final x in J.of(jsonDecode(r['v'] as String)).l('registers')) {
        if (x.s('id') == id && x.has('shiftId')) return '«${x.s('name')}» është e hapur në këtë pajisje. Mbylleni arkën, pastaj përditësoni.';
      }
    }
    return null;
  }

  Future<void> _server(Release r) async {
    if (r.level <= kLevel) return; // i njëjti server mjafton
    final int level;
    try {
      level = J.of(await api.call('/info')).i('level');
    } on Exception {
      throw const Fail('Serveri nuk u arrit. Ai kontrollohet para përditësimit, që versioni i ri të punojë me të.');
    }
    if (level < r.level) throw Fail('Versioni ${r.version} ka nevojë për një server më të ri. Përditësoni fillimisht serverin, pastaj këtë pajisje.');
  }

  Future<Directory> _dir() async => Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}marketetos-perditesimi');

  /// Pas përditësimit instaluesi i shkarkuar nuk duhet më.
  Future<void> clean() async {
    final d = await _dir();
    if (await d.exists()) await d.delete(recursive: true);
  }

  static Future<String> _sum(File f) async => '${await sha256.bind(f.openRead()).first}';

  /// Shkarkon, kontrollon dhe nis instaluesin. [progress] nga 0 në 1; [stop] e ndërpret shkarkimin.
  Future<void> install(Release r, {void Function(double)? progress, bool Function()? stop}) async {
    if (blocker() case final b?) throw Fail(b);
    await _server(r);
    if (platform == 'android' && launch == null && !(await _android.invokeMethod<bool>('allowed') ?? false)) {
      await _android.invokeMethod<void>('allow');
      throw const Fail('Lejojeni MarketetOS t\'i instalojë versionet e veta, kthehuni këtu dhe shtypni përsëri «Përditëso».');
    }
    final dir = await _dir(), f = File('${dir.path}${Platform.pathSeparator}${r.name}');
    if (!await f.exists() || await _sum(f) != r.sha) {
      if (await dir.exists()) await dir.delete(recursive: true);
      await dir.create(recursive: true);
      await _download(r, File('${f.path}.pjese'), progress, stop);
      await File('${f.path}.pjese').rename(f.path);
    }
    // Gjatë shkarkimit mund të jetë bërë një shitje.
    if (blocker() case final b?) throw Fail(b);
    await (launch ?? _launch)(f);
  }

  Future<void> _download(Release r, File f, void Function(double)? progress, bool Function()? stop) async {
    final c = _client(), out = f.openWrite();
    var n = 0;
    try {
      final x = await _open(c, Uri.parse(r.url));
      if (x.statusCode != 200) throw const HttpException('');
      await for (final part in x.timeout(const Duration(seconds: 30))) {
        if (stop?.call() ?? false) throw const Fail('Shkarkimi u ndërpre.');
        n += part.length;
        if (n > r.size) break;
        out.add(part);
        if (n % (1 << 18) < part.length) await out.flush();
        progress?.call(n / r.size);
      }
      await out.close();
    } on Fail {
      rethrow;
    } on FileSystemException {
      throw const Fail('Nuk ka vend të mjaftueshëm në këtë pajisje për versionin e ri.');
    } catch (_) {
      throw const Fail('Shkarkimi u ndërpre. Kontrolloni internetin dhe provoni përsëri; versioni i tanishëm vazhdon të punojë.');
    } finally {
      c.close(force: true);
      await out.close().catchError((_) {});
    }
    if (n != r.size || await _sum(f) != r.sha) {
      await f.delete();
      throw const Fail('Skedari i shkarkuar nuk është ai që u publikua, prandaj nuk u instalua. Provoni përsëri.');
    }
  }

  /// Argumentet e instaluesit te Windows-i: pa pyetje, dhe në fund e hap përsëri programin (`packaging/windows.iss`).
  static const windowsArgs = ['/SILENT', '/SP-', '/SUPPRESSMSGBOXES', '/NOCANCEL', '/NORESTART', '/UPDATE=1'];

  Future<void> _launch(File f) async {
    if (platform == 'windows') {
      await Process.start(f.path, windowsArgs, mode: ProcessStartMode.detached);
      // Skedarët e programit lirohen që instaluesi t'i zëvendësojë.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      exit(0);
    }
    try {
      await _android.invokeMethod<void>('install', f.path);
    } on PlatformException catch (e) {
      debugPrint('Instalimi: ${e.code} ${e.message}');
      throw Fail(switch (e.code) {
        'cancelled' => 'Përditësimi u anulua. Versioni i tanishëm vazhdon të punojë.',
        'key' => 'Ky version është nënshkruar me një çelës tjetër, prandaj Android-i nuk e vendos mbi të tanishmin. Dërgoni punën te serveri, çinstaloni aplikacionin dhe instalojeni të riun nga faqja e shkarkimit.',
        'space' => 'Nuk ka vend të mjaftueshëm në telefon për versionin e ri.',
        _ => 'Android-i nuk e instaloi versionin e ri (${e.message ?? e.code}). Versioni i tanishëm vazhdon të punojë.',
      });
    }
  }
}

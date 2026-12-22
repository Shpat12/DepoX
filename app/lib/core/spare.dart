import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'api.dart';
import 'local.dart';
import 'offline.dart';
import 'vault.dart';

/// Kopja e dytë jashtë këtij kompjuteri: në USB ose në një dosje të përbashkët të një arke tjetër. Gjithmonë e enkriptuar.
class Spare extends ChangeNotifier {
  Spare(this.local, this.offline) {
    offline.addListener(_queue);
    _queue();
  }
  final Local local;
  final Offline offline;
  static const _mark = 'MOS1';
  static const _keep = 14;

  /// off, offline (vetëm veprimet e padërguara) ose always (edhe kopja e përditshme e marketit).
  String get mode => local.get('spareMode') ?? 'off';
  String? get dir => local.get('spareDir');
  bool get on => mode != 'off' && dir != null;

  /// Pse kopja e fundit nuk u ruajt; arka vazhdon punën.
  String? problem;

  Future<void> setUp(String mode, String? dir) async {
    if (mode != 'off' && dir == null) throw const Fail('Zgjidhni dosjen ose USB-në ku ruhen kopjet.');
    if (dir != null && mode != 'off') await _probe(dir);
    local
      ..set('spareMode', mode == 'off' ? null : mode)
      ..set('spareDir', dir);
    _last = null;
    problem = null;
    await write();
    notifyListeners();
  }

  static Future<void> _probe(String dir) async {
    final f = File('$dir${Platform.pathSeparator}.marketetos-prove');
    try {
      await f.writeAsString('ok', flush: true);
      await f.delete();
    } on FileSystemException {
      throw const Fail('Në këtë dosje nuk shkruhet dot. Zgjidhni një tjetër.');
    }
  }

  void _queue() => unawaited(write());
  String? _last;
  bool _again = false;
  Future<void>? _running;

  /// Shkruan veprimet që presin internetin. Një skedar i vetëm për pajisje, i zëvendësuar i tëri çdo herë.
  Future<void> write() {
    _again = true;
    return _running ??= _loop().whenComplete(() => _running = null);
  }

  Future<void> _loop() async {
    while (_again && on) {
      _again = false;
      await _once();
    }
  }

  Future<void> _once() async {
    String? now;
    try {
      final rows = local.queueRows(), text = jsonEncode(rows);
      if (text != _last) {
        final f = File('$dir${Platform.pathSeparator}MarketetOS-pajisja-${local.vault.id.substring(0, 8)}.kopje');
        if (rows.isEmpty) {
          if (await f.exists()) await f.delete();
        } else {
          await _put(f, pack('queue', local.vault.key, utf8.encode(text), id: local.vault.id));
        }
        _last = text;
      }
    } on FileSystemException {
      now = 'Kopja në «$dir» nuk u ruajt. Kontrolloni nëse USB-ja është e lidhur.';
      _last = null;
    }
    if (now != problem) {
      problem = now;
      notifyListeners();
    }
  }

  static Future<void> _put(File f, List<int> bytes) async {
    final tmp = File('${f.path}.ri');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(f.path);
  }

  static Uint8List pack(String kind, Uint8List key, Uint8List data, {String id = '-'}) => Uint8List.fromList([...ascii.encode('$_mark $kind $id\n'), ...Vault.seal(key, data)]);

  /// Lexon kopjen; [keys] provohen me radhë.
  static Uint8List unpack(String kind, Uint8List file, List<Uint8List> keys) {
    final end = file.indexOf(10), head = end < 0 || end > 80 ? const <String>[] : String.fromCharCodes(file, 0, end).split(' ');
    if (head.length != 3 || head[0] != _mark) throw const Fail('Ky skedar nuk është kopje e MarketetOS.');
    if (head[1] != kind) throw Fail(kind == 'queue' ? 'Kjo është kopja e marketit. Zgjidhni skedarin që fillon me «MarketetOS-pajisja».' : 'Kjo kopje ka vetëm veprimet e një arke, jo tërë marketin.');
    final body = Uint8List.sublistView(file, end + 1);
    for (final k in keys) {
      if (Vault.open(k, body) case final data?) return data;
    }
    throw Fail(kind == 'queue' ? 'Asnjë çelës i këtij marketi nuk e hap kopjen, ose skedari është prishur.' : 'Kodi nuk e hap kopjen, ose skedari është prishur.');
  }

  /* ── Kopja e tërë marketit, me kodin e pronarit ── */
  static const _abc = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static String newCode() {
    final r = Random.secure();
    return [for (var g = 0; g < 5; g++) [for (var i = 0; i < 5; i++) _abc[r.nextInt(_abc.length)]].join()].join('-');
  }

  static Uint8List codeKey(String code) => Uint8List.fromList(sha256.convert(utf8.encode('marketetos-market:${code.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '')}')).bytes);

  String? code(String business) => switch (local.get('copyCode:$business')) { null => null, final s => local.vault.openText(s) };
  void setCode(String business, String code) => local.set('copyCode:$business', local.vault.sealText(code));

  Future<({String name, Uint8List bytes})> market(Api api, String business, String title) async {
    final c = code(business);
    if (c == null) throw const Fail('Krijoni fillimisht kodin e kopjes.');
    final data = await api.download('/settings/copy', limit: const Duration(minutes: 5)), key = codeKey(c);
    // Enkriptimi i një kopjeje të madhe zgjat: jashtë ekranit, që arka të mos ngrijë.
    final bytes = await Isolate.run(() => pack('market', key, data));
    final day = DateTime.now().toIso8601String().substring(0, 10);
    return (name: 'MarketetOS-${title.replaceAll(RegExp(r'[^\w\- ëçËÇ]'), '').trim()}-$day.kopje', bytes: bytes);
  }

  /// Një herë në ditë, kur pronari është i kyçur në këtë pajisje.
  Future<void> daily(Api api, String business, String title) async {
    final day = DateTime.now().toIso8601String().substring(0, 10), mark = 'copyDay:$business';
    if (mode != 'always' || dir == null || code(business) == null || local.get(mark) == day) return;
    try {
      final d = await market(api, business, title);
      await _put(File('$dir${Platform.pathSeparator}${d.name}'), d.bytes);
      local.set(mark, day);
      final prefix = d.name.substring(0, d.name.length - 16);
      final old = [for (final f in Directory(dir!).listSync().whereType<File>()) if (f.uri.pathSegments.last case final n when n.startsWith(prefix) && RegExp(r'-\d{4}-\d\d-\d\d\.kopje$').hasMatch(n)) f]..sort((a, b) => b.path.compareTo(a.path));
      for (final f in old.skip(_keep)) {
        await f.delete();
      }
    } on FileSystemException {
      problem = 'Kopja e përditshme në «$dir» nuk u ruajt. Kontrolloni nëse USB-ja është e lidhur.';
      notifyListeners();
    }
  }
}

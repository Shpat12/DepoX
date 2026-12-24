// Një faqe e rreme versionesh, si ajo e GitHub-it: lista, ridrejtimi te skedari dhe gabimet e rrjetit.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

class Releases {
  late HttpServer s;
  Uint8List body = Uint8List.fromList(List.generate(900000, (i) => i * 7 % 251));
  final list = <Map<String, Object?>>[];
  int served = 0;

  /// Ndërprerja pas kaq bajtësh; një bajt i ndryshuar; ngadalë.
  int? cut;
  bool corrupt = false, slow = false, down = false;
  String get site => 'http://127.0.0.1:${s.port}/releases';
  String get files => 'http://127.0.0.1:${s.port}/download/';

  Future<void> up() async {
    s = await HttpServer.bind('127.0.0.1', 0);
    s.listen((q) async {
      final r = q.response;
      try {
        if (down) {
          r.statusCode = 403;
        } else if (q.uri.path == '/releases') {
          r.write(jsonEncode(list));
        } else if (q.uri.path.startsWith('/download/')) {
          r.statusCode = 302;
          r.headers.set('location', '/object${q.uri.path}');
        } else {
          served++;
          final b = Uint8List.fromList(body);
          if (corrupt) b[500] ^= 1;
          r.contentLength = b.length;
          for (var i = 0; i < b.length; i += 30000) {
            if (cut != null && i >= cut!) break; // më pak bajt se sa u premtua: lidhja mbyllet
            r.add(Uint8List.sublistView(b, i, i + 30000 > b.length ? b.length : i + 30000));
            await r.flush();
            if (slow) await Future<void>.delayed(const Duration(milliseconds: 60));
          }
        }
        await r.close();
      } catch (_) {}
    });
  }

  void add(String version, {String platform = 'windows', int level = 5, bool draft = false, String? url, String? digest, String? name}) {
    final n = name ?? 'MarketetOS-$version-${platform == 'windows' ? 'windows.exe' : 'android.apk'}';
    list.add({
      'tag_name': '$platform-$version', 'draft': draft, 'prerelease': false, 'body': 'Version prove. Niveli i serverit: $level',
      'assets': [{'name': n, 'size': body.length, 'digest': digest ?? 'sha256:${sha256.convert(body)}', 'browser_download_url': url ?? '$files$platform-$version/$n'}],
    });
  }
}

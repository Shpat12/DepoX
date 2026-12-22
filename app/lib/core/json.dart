import 'dart:convert';

/// Një rresht JSON nga serveri, me lexim të sigurt të fushave.
extension type J(Map<String, dynamic> m) {
  static J of(Object? v) => J((v as Map).cast<String, dynamic>());
  static List<J> list(Object? v) => [for (final x in (v as List? ?? const [])) J.of(x)];

  String s(String k) => m[k]?.toString() ?? '';
  String? sn(String k) => (m[k]?.toString() ?? '').isEmpty ? null : m[k].toString();
  double n(String k) => (m[k] as num?)?.toDouble() ?? 0;
  double? nn(String k) => (m[k] as num?)?.toDouble();
  int i(String k) => (m[k] as num?)?.toInt() ?? 0;
  bool b(String k) => m[k] == true;
  bool has(String k) => m[k] != null;
  J j(String k) => J.of(m[k]);
  String text() => jsonEncode(m);
  List<J> l(String k) => J.list(m[k]);
  List<String> ss(String k) => [for (final x in (m[k] as List? ?? const [])) x.toString()];
}

/// Parametrat e adresës; vlerat bosh lihen jashtë.
String qs(Map<String, Object?> o) {
  final p = {for (final e in o.entries) if (e.value != null && '${e.value}'.isNotEmpty) e.key: '${e.value}'};
  return p.isEmpty ? '' : '?${Uri(queryParameters: p).query}';
}

Map<K, List<T>> groupBy<T, K>(Iterable<T> list, K Function(T) key) {
  final m = <K, List<T>>{};
  for (final x in list) {
    (m[key(x)] ??= []).add(x);
  }
  return m;
}

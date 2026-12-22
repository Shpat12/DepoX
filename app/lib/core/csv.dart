import 'dart:convert';

import 'api.dart' show Fail;
import 'money.dart';

const _heads = {
  'name': ['emri', 'produkti', 'name', 'emertimi', 'artikulli'], 'barcode': ['barkodi', 'barcode', 'kodi', 'ean'], 'category': ['kategoria', 'category', 'grupi'], 'unit': ['njesia', 'unit', 'njm'],
  'salePrice': ['cmimi shitjes', 'cmimi i shitjes', 'shitja', 'cmimi', 'price'], 'costPrice': ['cmimi blerjes', 'cmimi i blerjes', 'blerja', 'kosto', 'cost'], 'vatRate': ['tvsh', 'vat'], 'minStock': ['minimumi', 'stoku minimal', 'min'], 'stock': ['stoku', 'sasia', 'stock', 'gjendja'],
};
const _texts = {'name', 'barcode', 'category', 'unit'};
String _plain(String s) => s.toLowerCase().replaceAll('ë', 'e').replaceAll('ç', 'c').replaceAll(RegExp('[%_]'), ' ').trim();

const csvTemplate = '\ufeffEmri;Barkodi;Kategoria;Njësia;Çmimi i shitjes;Çmimi i blerjes;TVSH;Stoku minimal;Stoku\r\nQumësht 1L;3830001000011;Bulmet;copë;1,19;0,92;8;24;60\r\n';

/// Excel ruan herë në UTF-8, herë në Windows-1252.
String decodeCsv(List<int> bytes) {
  String t;
  try {
    t = utf8.decode(bytes);
  } on FormatException {
    t = latin1.decode(bytes).replaceAll('\x80', '€');
  }
  return t.startsWith('\ufeff') ? t.substring(1) : t;
}

List<List<String>> parseCsv(String text) {
  final first = text.split('\n').first;
  final sep = ([';', '\t', ',']..sort((a, b) => first.split(b).length - first.split(a).length)).first;
  final rows = <List<String>>[[]];
  final cell = StringBuffer();
  var quoted = false;
  void end() {
    rows.last.add(cell.toString());
    cell.clear();
  }

  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c != '"') {
        cell.write(c);
      } else if (i + 1 < text.length && text[i + 1] == '"') {
        cell.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (c == '"') {
      quoted = true;
    } else if (c == sep) {
      end();
    } else if (c == '\n') {
      end();
      rows.add([]);
    } else if (c != '\r') {
      cell.write(c);
    }
  }
  end();
  return [for (final r in rows) if (r.any((x) => x.trim().isNotEmpty)) r];
}

List<Map<String, dynamic>> readProducts(List<int> bytes) {
  final rows = parseCsv(decodeCsv(bytes));
  final map = [for (final h in rows.isEmpty ? const <String>[] : rows.first) _heads.entries.where((e) => e.value.contains(_plain(h))).map((e) => e.key).firstOrNull];
  if (!map.contains('name') || !map.contains('salePrice')) throw const Fail('Rreshti i parë duhet të ketë së paku kolonat «Emri» dhe «Çmimi i shitjes».');
  final out = <Map<String, dynamic>>[];
  for (var n = 1; n < rows.length; n++) {
    final o = <String, dynamic>{};
    for (var i = 0; i < map.length; i++) {
      final k = map[i];
      if (k == null) continue;
      final v = i < rows[n].length ? rows[n][i].trim() : '';
      final x = _texts.contains(k) ? null : parseNum(v);
      if (!_texts.contains(k) && v.isNotEmpty && x == null) throw Fail('Rreshti ${n + 1}: «$v» nuk është numër.');
      o[k] = _texts.contains(k) ? v : x;
    }
    // Excel i kthen barkodet e gjata në 5.449E+12 dhe i humb shifrat.
    if (RegExp(r'e\+', caseSensitive: false).hasMatch('${o['barcode'] ?? ''}')) throw Fail('Rreshti ${n + 1}: barkodi «${o['barcode']}» është prishur nga Excel. Vendoseni kolonën si «Text» dhe ruajeni përsëri.');
    out.add(o);
  }
  if (out.isEmpty) throw const Fail('Skedari nuk ka asnjë produkt.');
  return out;
}

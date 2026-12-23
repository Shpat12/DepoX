import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:html/parser.dart' as html;
import 'package:xml/xml.dart';

import 'api.dart' show Fail;

/// Një fletë e skedarit. Qeliza është tekst, ose numër kur skedari vetë e thotë që është numër.
class Sheet {
  Sheet(this.name, List<List<Object?>> rows) : rows = _tidy(rows);
  final String name;
  final List<List<Object?>> rows;
  int get width => rows.fold(0, (a, r) => max(a, r.length));

  static List<List<Object?>> _tidy(List<List<Object?>> rows) {
    final out = [for (final r in rows) r.sublist(0, min(r.length, kCols))];
    while (out.isNotEmpty && out.last.every((c) => cellText(c).isEmpty)) {
      out.removeLast();
    }
    return out;
  }
}

const kRows = 30000, kCols = 80, _most = 25 << 20;

/// Llojet që mund të zgjidhen; vetë lloji njihet nga përmbajtja, jo nga emri.
const kTableTypes = ['xlsx', 'xls', 'csv', 'txt', 'tsv', 'ods', 'xml', 'json', 'dbf', 'html', 'htm', 'xlsm'];

/// Numri si në skedar: 5449000000439, jo 5.449000000439E+12.
String cellText(Object? c) => switch (c) {
      null => '',
      final num n => n == n.roundToDouble() && n.abs() < 1e15 ? n.toStringAsFixed(0) : '$n',
      _ => '$c'.replaceAll(RegExp(r'[\s\u00a0]+'), ' ').trim(),
    };

/// Hap çdo skedar tabele. Hedh [Fail] me arsyen kur nuk hapet.
List<Sheet> readTables(Uint8List b) {
  if (b.isEmpty) throw const Fail('Skedari është bosh.');
  if (b.length > _most) throw const Fail('Skedari është shumë i madh, më së shumti 25 MB.');
  List<Sheet> all;
  try {
    all = _read(b);
  } on Fail {
    rethrow;
  } catch (_) {
    throw const Fail('Skedari nuk u hap: është i prishur ose i një lloji që nuk e njohim. Ruajeni si Excel (.xlsx) ose CSV dhe provoni përsëri.');
  }
  all = [for (final s in all) if (s.rows.isNotEmpty) s];
  if (all.isEmpty) throw const Fail('Skedari nuk ka asnjë rresht.');
  if (all.any((s) => s.rows.length > kRows)) throw const Fail('Skedari ka më shumë se 30.000 rreshta. Ndajeni në disa skedarë.');
  return all;
}

List<Sheet> _read(Uint8List b) {
  if (b.length > 4 && b[0] == 0x50 && b[1] == 0x4b) return _zip(b);
  if (b.length > 512 && b[0] == 0xd0 && b[1] == 0xcf && b[2] == 0x11 && b[3] == 0xe0) return _Xls(_compound(b)).sheets();
  if (String.fromCharCodes(b.take(4)) == '%PDF') throw const Fail('Ky është PDF. Eksportojeni listën si Excel ose CSV.');
  if (_isDbf(b)) return [Sheet('', _dbf(b))];
  final text = decodeText(b), head = text.trimLeft();
  if (head.contains('\x00')) throw const Fail('Ky lloj skedari nuk njihet. Eksportojeni listën si Excel (.xlsx) ose CSV.');
  if (head.startsWith('<')) {
    if (RegExp(r'<(html|table|!doctype html)', caseSensitive: false).hasMatch(head.substring(0, min(head.length, 4000))) && !head.contains('<Workbook')) return _html(text);
    return _xml(head);
  }
  if (head.startsWith('{') || head.startsWith('[')) {
    try {
      return [Sheet('', _records(jsonDecode(text)))];
    } on FormatException {
      // Një tekst i zakonshëm që nis me kllapë.
    }
  }
  return [Sheet('', parseText(text))];
}

/* ── Teksti ── */

const _win = {0x80: '€', 0x82: '‚', 0x84: '„', 0x85: '…', 0x91: '‘', 0x92: '’', 0x93: '“', 0x94: '”', 0x96: '–', 0x97: '—'};

/// UTF-8, UTF-16 (Excel «Unicode Text») ose Windows-1252; ë dhe ç janë njësoj edhe në 1250.
String decodeText(Uint8List b) {
  if (b.length > 1 && (b[0] == 0xff && b[1] == 0xfe || b[0] == 0xfe && b[1] == 0xff)) {
    final d = ByteData.sublistView(b), e = b[0] == 0xff ? Endian.little : Endian.big;
    return String.fromCharCodes([for (var i = 2; i + 1 < b.length; i += 2) d.getUint16(i, e)]);
  }
  String t;
  try {
    t = utf8.decode(b);
  } on FormatException {
    t = String.fromCharCodes(b).replaceAllMapped(RegExp('[\x80-\x9f]'), (m) => _win[m[0]!.codeUnitAt(0)] ?? '');
  }
  return t.startsWith('\ufeff') ? t.substring(1) : t;
}

/// Ndarësi është ai që i ndan rreshtat në po aq kolona, jo ai që del më shpesh në rreshtin e parë.
String _separator(String text) {
  final lines = const LineSplitter().convert(text.length > 200000 ? text.substring(0, 200000) : text).where((l) => l.trim().isNotEmpty).take(200).toList();
  var best = ';', score = 0.0;
  for (final s in [';', '\t', '|', ',']) {
    final seen = <int, int>{};
    for (final l in lines) {
      // Presja brenda thonjëzave dhe ajo e numrave «1,20» me ndarës tjetër nuk numërohen.
      final n = l.replaceAll(RegExp('"[^"]*"'), '').split(s).length;
      if (n > 1) seen[n] = (seen[n] ?? 0) + 1;
    }
    if (seen.isEmpty) continue;
    final top = seen.entries.reduce((a, b) => b.value > a.value || (b.value == a.value && b.key > a.key) ? b : a), x = top.value * (1 + min(top.key, 12) / 40) * (s == ',' ? .8 : 1);
    if (x > score) (best, score) = (s, x);
  }
  return best;
}

List<List<Object?>> parseText(String text) {
  var sep = _separator(text);
  final first = RegExp(r'^sep=(.)\r?\n').firstMatch(text);
  if (first != null) (sep, text) = (first[1]!, text.substring(first.end));
  final rows = <List<Object?>>[[]], cell = StringBuffer();
  var quoted = false;
  void end() {
    rows.last.add(cell.toString().trim());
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
    } else if (c == '"' && cell.toString().trim().isEmpty && _closes(text, i + 1, sep)) {
      cell.clear();
      quoted = true;
    } else if (c == sep) {
      end();
    } else if (c == '\n' || c == '\r') {
      if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      end();
      rows.add([]);
    } else {
      cell.write(c);
    }
  }
  end();
  return rows;
}

/// Thonjëza që nuk mbyllet (p.sh. «19" monitor») është shenjë e tekstit: përndryshe do ta gëlltiste tërë skedarin.
bool _closes(String t, int from, String sep) {
  for (var i = from; i < t.length && i < from + 2000; i++) {
    if (t[i] != '"') continue;
    if (i + 1 < t.length && t[i + 1] == '"') {
      i++;
      continue;
    }
    final after = t.substring(i + 1, min(t.length, i + 4)).trimLeft();
    return after.isEmpty || t[i + 1] == '\n' || t[i + 1] == '\r' || after.startsWith(sep) || t[i + 1] == sep;
  }
  return false;
}

/* ── Excel i ri dhe LibreOffice ── */

List<Sheet> _zip(Uint8List b) {
  final z = ZipDecoder().decodeBytes(b);
  if (z.files.fold(0, (a, f) => a + f.size) > 400 << 20) throw const Fail('Skedari është shumë i madh.');
  XmlDocument? doc(String name) => switch (z.findFile(name)) { null => null, final f => XmlDocument.parse(utf8.decode(f.content as List<int>, allowMalformed: true)) };
  if (z.findFile('xl/workbook.xml') != null) return _xlsx(doc);
  if (z.findFile('content.xml') != null) return _ods(doc('content.xml')!);
  if (z.findFile('xl/workbook.bin') != null) throw const Fail('Ky lloj Excel-i (.xlsb) nuk hapet. Ruajeni si .xlsx.');
  final inside = z.files.where((f) => f.isFile && RegExp(r'\.(xlsx?|csv|txt|ods|xml|json|dbf)$', caseSensitive: false).hasMatch(f.name)).toList();
  if (inside.length == 1) return _read(Uint8List.fromList(inside.single.content as List<int>));
  throw const Fail('Ky skedar ZIP nuk është tabelë. Hapeni dhe zgjidhni skedarin brenda tij.');
}

Iterable<XmlElement> _kids(XmlElement e, String n) => e.childElements.where((x) => x.name.local == n);
Iterable<XmlElement> _deep(XmlNode e, String n) => e.descendantElements.where((x) => x.name.local == n);
String? _attr(XmlElement e, String n) => e.attributes.where((a) => a.name.local == n).firstOrNull?.value;

void _put(List<Object?> row, int col, Object? v) {
  if (col >= kCols) return;
  while (row.length <= col) {
    row.add(null);
  }
  row[col] = v;
}

List<Sheet> _xlsx(XmlDocument? Function(String) doc) {
  final book = doc('xl/workbook.xml')!, rels = {for (final r in _deep(doc('xl/_rels/workbook.xml.rels')!, 'Relationship')) _attr(r, 'Id')!: _attr(r, 'Target')!};
  String text(XmlElement e) => [for (final t in _deep(e, 't')) if (!t.ancestorElements.any((a) => a.name.local == 'rPh')) t.innerText].join();
  final shared = [for (final si in switch (doc('xl/sharedStrings.xml')) { null => const <XmlElement>[], final d => _kids(d.rootElement, 'si') }) text(si)];
  // Barkodi 0012345678905 si numër me format «0000000000000»: zerat e parë janë vetëm te formati.
  final pad = <int, int>{};
  if (doc('xl/styles.xml') case final st?) {
    final zeros = {for (final f in _deep(st, 'numFmt')) if (RegExp(r'^0{3,}$').hasMatch(_attr(f, 'formatCode') ?? '')) _attr(f, 'numFmtId')!: _attr(f, 'formatCode')!.length};
    final xfs = _deep(st, 'cellXfs').firstOrNull;
    for (final (i, x) in xfs == null ? const <(int, XmlElement)>[] : _kids(xfs, 'xf').indexed) {
      if (zeros[_attr(x, 'numFmtId')] case final n?) pad[i] = n;
    }
  }
  final out = <Sheet>[];
  for (final s in _deep(book, 'sheet')) {
    final target = rels[s.attributes.where((a) => a.name.local == 'id').firstOrNull?.value];
    if (target == null) continue;
    final d = doc(target.startsWith('/') ? target.substring(1) : 'xl/$target');
    if (d == null) continue;
    final rows = <List<Object?>>[];
    for (final r in _deep(d, 'row')) {
      final at = (int.tryParse(_attr(r, 'r') ?? '') ?? rows.length + 1) - 1;
      if (at > kRows + 1) break;
      while (rows.length <= at) {
        rows.add([]);
      }
      var next = 0;
      for (final c in _kids(r, 'c')) {
        final ref = _attr(c, 'r');
        final col = ref == null ? next : RegExp('^[A-Z]+').firstMatch(ref)![0]!.codeUnits.fold(0, (a, u) => a * 26 + u - 64) - 1;
        next = col + 1;
        final v = _kids(c, 'v').firstOrNull?.innerText;
        _put(rows[at], col, switch (_attr(c, 't')) {
          's' => v == null ? null : shared.elementAtOrNull(int.parse(v)),
          'inlineStr' => text(c),
          'str' => v,
          'b' => v == '1' ? 'po' : 'jo',
          'e' => null,
          _ => switch (num.tryParse(v ?? '')) { null => v, final n => pad[int.tryParse(_attr(c, 's') ?? '')] == null ? n : cellText(n).padLeft(pad[int.parse(_attr(c, 's')!)]!, '0') },
        });
      }
    }
    out.add(Sheet(_attr(s, 'name') ?? '', rows));
  }
  return out;
}

List<Sheet> _ods(XmlDocument d) => [
      for (final t in _deep(d, 'table').where((t) => t.name.prefix == 'table' || t.name.local == 'table'))
        Sheet(_attr(t, 'name') ?? '', () {
          final rows = <List<Object?>>[];
          for (final r in _deep(t, 'table-row')) {
            final row = <Object?>[];
            for (final c in r.childElements) {
              final times = min(int.tryParse(_attr(c, 'number-columns-repeated') ?? '') ?? 1, kCols - row.length);
              final value = const {'float', 'currency', 'percentage'}.contains(_attr(c, 'value-type')) ? num.tryParse(_attr(c, 'value') ?? '') : null;
              final text = _deep(c, 'p').map((p) => p.innerText).join(' ');
              // Zerat e parë të barkodit janë vetëm te teksti që shihet.
              row.addAll(List.filled(max(times, 0), RegExp(r'^0\d{2,}$').hasMatch(text) ? text : value ?? (text.isEmpty ? null : text)));
            }
            final times = int.tryParse(_attr(r, 'number-rows-repeated') ?? '') ?? 1;
            // Fundi i fletës është një rresht bosh i përsëritur një milion herë.
            for (var i = 0; i < (row.every((x) => x == null) ? min(times, 3) : min(times, kRows)); i++) {
              rows.add([...row]);
            }
          }
          return rows;
        }()),
    ];

/* ── HTML dhe XML ── */

/// Shumë programe e ruajnë një faqe HTML me emrin «.xls».
List<Sheet> _html(String text) => [
      for (final (i, t) in html.parse(text).querySelectorAll('table').indexed)
        if (t.querySelector('table') == null)
          Sheet('Tabela ${i + 1}', [
            for (final r in t.querySelectorAll('tr'))
              [
                for (final c in r.children.where((c) => c.localName == 'td' || c.localName == 'th')) ...[
                  c.text.trim(),
                  for (var k = 1; k < min(int.tryParse(c.attributes['colspan'] ?? '') ?? 1, kCols); k++) null,
                ],
              ],
          ]),
    ];

List<Sheet> _xml(String text) {
  final d = XmlDocument.parse(text);
  if (d.rootElement.name.local == 'Workbook') {
    return [
      for (final s in _deep(d, 'Worksheet'))
        Sheet(_attr(s, 'Name') ?? '', () {
          final rows = <List<Object?>>[];
          for (final r in _deep(s, 'Row')) {
            final at = min((int.tryParse(_attr(r, 'Index') ?? '') ?? rows.length + 1) - 1, kRows + 1);
            while (rows.length <= at) {
              rows.add([]);
            }
            var col = 0;
            for (final c in _kids(r, 'Cell')) {
              col = (int.tryParse(_attr(c, 'Index') ?? '') ?? col + 1) - 1;
              final v = _kids(c, 'Data').firstOrNull;
              _put(rows[at], col, v == null ? null : _attr(v, 'Type') == 'Number' ? num.tryParse(v.innerText) ?? v.innerText : v.innerText);
              col += 1 + (int.tryParse(_attr(c, 'MergeAcross') ?? '') ?? 0);
            }
          }
          return rows;
        }()),
    ];
  }
  // XML i zakonshëm: elementi që përsëritet më shumë dhe ka fusha është një produkt.
  final groups = <String, List<XmlElement>>{};
  for (final e in d.descendantElements) {
    if (e.childElements.any((c) => c.childElements.isEmpty) || e.attributes.length > 1) (groups[e.name.local] ??= []).add(e);
  }
  if (groups.isEmpty) throw const Fail('Ky skedar XML nuk ka listë produktesh.');
  final list = groups.values.reduce((a, b) => b.length > a.length ? b : a);
  return [
    Sheet('', _records([
      for (final e in list) {for (final a in e.attributes) a.name.local: a.value, for (final c in e.childElements) c.name.local: c.innerText},
    ])),
  ];
}

/// Lista më e gjatë e objekteve, me emrat e fushave si tituj.
List<List<Object?>> _records(Object? data) {
  List<Map> best = const [];
  void look(Object? x, int depth) {
    if (depth > 6) return;
    if (x is List) {
      final l = x.whereType<Map>().toList();
      if (l.length > best.length) best = l;
    }
    for (final v in x is List ? x.take(50) : x is Map ? x.values : const []) {
      look(v, depth + 1);
    }
  }

  look(data, 0);
  if (best.isEmpty) throw const Fail('Skedari nuk ka listë produktesh.');
  final heads = {for (final m in best) ...m.keys.map((k) => '$k')}.take(kCols).toList();
  return [heads, for (final m in best) [for (final h in heads) switch (m[h]) { final num n => n, final List l => l.join(', '), final Map x => x['name'] ?? x['emri'] ?? '', null => null, final v => '$v' }]];
}

/* ── DBF: programet e vjetra (FoxPro, Clipper) ── */

bool _isDbf(Uint8List b) {
  if (b.length < 66 || !const {0x02, 0x03, 0x30, 0x31, 0x32, 0x43, 0x83, 0x8b, 0xcb, 0xf5, 0xfb}.contains(b[0]) || b[2] < 1 || b[2] > 12 || b[3] < 1 || b[3] > 31) return false;
  final d = ByteData.sublistView(b), head = d.getUint16(8, Endian.little), size = d.getUint16(10, Endian.little);
  return head > 32 && head < b.length + 1 && size > 1 && RegExp(r'^[A-Za-z_]').hasMatch(String.fromCharCode(b[32]));
}

List<List<Object?>> _dbf(Uint8List b) {
  final d = ByteData.sublistView(b), n = d.getUint32(4, Endian.little), head = d.getUint16(8, Endian.little), size = d.getUint16(10, Endian.little);
  // DOS (437, 850, 852) i shkruan ë dhe ç ndryshe nga Windows-i.
  final dos = const {0x01, 0x02, 0x64, 0x1f, 0x22, 0x23}.contains(b[29]);
  String text(int from, int len) {
    final s = b.sublist(from, min(from + len, b.length));
    if (!dos) return decodeText(s).trim();
    return String.fromCharCodes([for (final x in s) const {0x89: 0xeb, 0x87: 0xe7, 0xd3: 0xcb, 0x80: 0xc7}[x] ?? x]).trim();
  }

  final fields = <(String, String, int, int)>[];
  var at = 1;
  for (var p = 32; p + 32 <= head && b[p] != 0x0d; p += 32) {
    final name = String.fromCharCodes(b.sublist(p, p + 11).takeWhile((c) => c != 0)), len = b[p + 16];
    fields.add((name, String.fromCharCode(b[p + 11]), at, len));
    at += len;
  }
  return [
    [for (final f in fields) f.$1],
    for (var i = 0, p = head; i < n && i <= kRows && p + size <= b.length; i++, p += size)
      if (b[p] != 0x2a) // e fshirë
        [
          for (final (_, type, off, len) in fields)
            switch (type) {
              'N' || 'F' => num.tryParse(text(p + off, len).replaceAll(',', '.')),
              'I' => d.getInt32(p + off, Endian.little),
              'B' when len == 8 => d.getFloat64(p + off, Endian.little),
              'Y' => d.getInt64(p + off, Endian.little) / 10000,
              'M' || 'G' || 'P' || '0' => null,
              _ => text(p + off, len),
            },
        ],
  ];
}

/* ── Excel i vjetër (.xls) ── */

/// Rrjedha «Workbook» brenda skedarit të përbërë OLE.
Uint8List _compound(Uint8List b) {
  final d = ByteData.sublistView(b);
  int u32(int p) => d.getUint32(p, Endian.little);
  final ss = 1 << d.getUint16(30, Endian.little), ms = 1 << d.getUint16(32, Endian.little);
  const end = 0xfffffffa;
  if (ss != 512 && ss != 4096) throw const FormatException();
  int off(int sector) => (sector + 1) * ss;
  final difat = [for (var i = 0; i < 109; i++) u32(76 + i * 4)];
  for (var s = u32(68), i = 0; s < end && i < 1000; i++) {
    for (var k = 0; k < ss ~/ 4 - 1; k++) {
      difat.add(u32(off(s) + k * 4));
    }
    s = u32(off(s) + ss - 4);
  }
  final fat = <int>[for (final s in difat) if (s < end) for (var k = 0; k < ss ~/ 4; k++) off(s) + k * 4 + 4 <= b.length ? u32(off(s) + k * 4) : 0xffffffff];
  Uint8List chain(int start, List<int> table, Uint8List src, int size, int Function(int) at) {
    final out = BytesBuilder(copy: false);
    for (var s = start, i = 0; s < end && s < table.length && i <= table.length; s = table[s], i++) {
      out.add(Uint8List.sublistView(src, min(at(s), src.length), min(at(s) + size, src.length)));
    }
    return out.takeBytes();
  }

  final dir = chain(u32(48), fat, b, ss, off), dd = ByteData.sublistView(dir);
  final cutoff = u32(56), miniFat = ByteData.sublistView(chain(u32(60), fat, b, ss, off));
  final mini = [for (var i = 0; i + 4 <= miniFat.lengthInBytes; i += 4) miniFat.getUint32(i, Endian.little)];
  Uint8List root = Uint8List(0);
  for (var p = 0; p + 128 <= dir.length; p += 128) {
    final len = dd.getUint16(p + 64, Endian.little), start = dd.getUint32(p + 116, Endian.little), size = dd.getUint32(p + 120, Endian.little);
    if (dir[p + 66] == 5) root = chain(start, fat, b, ss, off);
    if (dir[p + 66] != 2 || len < 2) continue;
    final name = String.fromCharCodes([for (var i = 0; i < min(len, 64) - 2; i += 2) dd.getUint16(p + i, Endian.little)]);
    if (name != 'Workbook' && name != 'Book') continue;
    final s = size < cutoff ? chain(start, mini, root, ms, (x) => x * ms) : chain(start, fat, b, ss, off);
    return Uint8List.sublistView(s, 0, min(size, s.length));
  }
  throw const Fail('Ky nuk është skedar Excel-i.');
}

class _Xls {
  _Xls(this.b) : d = ByteData.sublistView(b);
  final Uint8List b;
  final ByteData d;
  bool v8 = true;
  final shared = <String>[], _zeros = <int, int>{}, _pad = <int?>[];

  /// Numri me format «0000000000000» i ka zerat e parë vetëm te formati.
  Object _shown(double v, int xf) => switch (_pad.elementAtOrNull(xf)) { null => v, final n => cellText(v).padLeft(n, '0') };
  int u16(int p) => d.getUint16(p, Endian.little);
  int u32(int p) => d.getUint32(p, Endian.little);

  static double _rk(int v) {
    final x = v & 2 != 0 ? (v.toSigned(32) >> 2).toDouble() : (ByteData(8)..setUint32(4, v & 0xfffffffc, Endian.little)).getFloat64(0, Endian.little);
    return v & 1 != 0 ? x / 100 : x;
  }

  String _bytes(int p, int n) => decodeText(Uint8List.sublistView(b, p, min(p + n, b.length)));

  /// Teksti i një qelize: BIFF8 ka një shenjë që tregon a janë shkronjat me një apo dy bajta.
  String _string(int p, int n) {
    if (!v8) return _bytes(p, n);
    final wide = b[p] & 1 != 0;
    return String.fromCharCodes([for (var i = 0; i < n; i++) wide ? u16(p + 1 + i * 2) : b[p + 1 + i]]);
  }

  /// Lista e teksteve vazhdon në disa copa, dhe një tekst mund të ndahet në mes, me shenjë të re në fillim të copës.
  void _sst(List<(int, int)> parts) {
    var part = 0;
    var (p, stop) = parts[0];
    bool next() {
      if (++part >= parts.length) return false;
      (p, stop) = parts[part];
      return true;
    }

    int take(int n) {
      if (p >= stop && !next()) throw const FormatException();
      final v = n == 1 ? b[p] : n == 2 ? u16(p) : u32(p);
      p += n;
      return v;
    }

    void skip(int n) {
      while (n > 0) {
        if (p >= stop && !next()) return;
        final k = min(n, stop - p);
        p += k;
        n -= k;
      }
    }

    p += 4;
    final count = take(4);
    for (var i = 0; i < count; i++) {
      if (p >= stop && !next()) return;
      final n = take(2);
      var flags = take(1);
      final runs = flags & 8 != 0 ? take(2) : 0, ext = flags & 4 != 0 ? take(4) : 0;
      final chars = <int>[];
      while (chars.length < n) {
        if (p >= stop) {
          if (!next()) return;
          flags = b[p++];
        }
        if (flags & 1 != 0) {
          chars.add(u16(p));
          p += 2;
        } else {
          chars.add(b[p++]);
        }
      }
      skip(runs * 4 + ext);
      shared.add(String.fromCharCodes(chars));
    }
  }

  List<Sheet> sheets() {
    final list = <(String, int)>[];
    for (var p = 0; p + 4 <= b.length;) {
      final id = u16(p), len = u16(p + 2), at = p + 4;
      p = at + len;
      if (id == 0x809 && at == 4) v8 = u16(at) == 0x600;
      if (id == 0x2f) throw const Fail('Skedari është i mbyllur me fjalëkalim. Hapeni në Excel, hiqeni fjalëkalimin dhe ruajeni përsëri.');
      if (id == 0x85 && b[at + 5] == 0) list.add((v8 ? _string(at + 7, b[at + 6]) : _bytes(at + 7, b[at + 6]), u32(at)));
      if (id == 0x41e) {
        final f = v8 ? _string(at + 4, u16(at + 2)) : _bytes(at + 3, b[at + 2]);
        if (RegExp(r'^0{3,}$').hasMatch(f)) _zeros[u16(at)] = f.length;
      }
      if (id == 0xe0) _pad.add(_zeros[u16(at + 2)]);
      if (id == 0xfc) {
        final parts = [(at, p)];
        while (p + 4 <= b.length && u16(p) == 0x3c) {
          parts.add((p + 4, p + 4 + u16(p + 2)));
          p += 4 + u16(p + 2);
        }
        _sst(parts);
      }
      if (id == 0x0a) break;
    }
    return [for (final (name, from) in list) Sheet(name, _cells(from))];
  }

  List<List<Object?>> _cells(int p) {
    final rows = <List<Object?>>[];
    void put(int r, int c, Object? v) {
      if (r > kRows + 1) return;
      while (rows.length <= r) {
        rows.add([]);
      }
      _put(rows[r], c, v);
    }

    (int, int)? formula;
    while (p + 4 <= b.length) {
      final id = u16(p), len = u16(p + 2), at = p + 4;
      p = at + len;
      if (id == 0x0a) break;
      if (p > b.length) break;
      switch (id) {
        case 0xfd:
          put(u16(at), u16(at + 2), shared.elementAtOrNull(u32(at + 6)));
        case 0x203:
          put(u16(at), u16(at + 2), _shown(d.getFloat64(at + 6, Endian.little), u16(at + 4)));
        case 0x27e:
          put(u16(at), u16(at + 2), _shown(_rk(u32(at + 6)), u16(at + 4)));
        case 0xbd:
          for (var i = 0; i < (len - 6) ~/ 6; i++) {
            put(u16(at), u16(at + 2) + i, _shown(_rk(u32(at + 6 + i * 6)), u16(at + 4 + i * 6)));
          }
        case 0x204 || 0xd6:
          put(u16(at), u16(at + 2), _string(at + 8, u16(at + 6)));
        case 0x06 || 0x206 || 0x406:
          if (u16(at + 12) != 0xffff) {
            put(u16(at), u16(at + 2), d.getFloat64(at + 6, Endian.little));
          } else if (b[at + 6] == 0) {
            formula = (u16(at), u16(at + 2));
          }
        case 0x207:
          if (formula case (final r, final c)?) put(r, c, _string(at + 2, u16(at)));
          formula = null;
      }
    }
    return rows;
  }
}

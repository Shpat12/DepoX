import 'barcode.dart';
import 'json.dart';
import 'money.dart';
import 'table.dart';

/// Fushat që mund të merren nga një skedar, me emrat që sheh përdoruesi.
const kFields = {
  'name': 'Emri', 'barcode': 'Barkodi', 'salePrice': 'Çmimi i shitjes', 'costPrice': 'Çmimi i blerjes', 'stock': 'Stoku', 'category': 'Kategoria', 'unit': 'Njësia', 'vatRate': 'TVSH %', 'minStock': 'Stoku minimal',
};
const _numbers = {'salePrice', 'costPrice', 'stock', 'vatRate', 'minStock'};

String plain(Object? s) => cellText(s).toLowerCase().replaceAll('ë', 'e').replaceAll('ç', 'c').replaceAll(RegExp(r'[^a-z0-9 ]'), ' ').replaceAll(RegExp(' +'), ' ').trim();

/// Emrat e kolonave që përdorin programet; radha ka rëndësi: «Çmimi i blerjes» shikohet para «Çmimi».
final _heads = [
  ('barcode', RegExp(r'barkod|bar kod|barcode|bar code|\bean|gtin|\bupc\b')),
  ('', RegExp(r'^(shifra|kodi|sifra|code|id|nr|numri|rb|no)\b|vlera|shuma|total|marzh|rabat')),
  ('vatRate', RegExp(r'tvsh|\bvat\b|\btax\b|\bpdv\b')),
  ('costPrice', RegExp(r'blerj|furniz|kosto|\bcost\b|purchase|nabav|cmimi? (i )?hyr')),
  ('salePrice', RegExp(r'shitj|shites|\bcmim|\bcm\b|price|retail|\bcena\b|cijena|prodaj')),
  ('minStock', RegExp(r'\bmin')),
  ('stock', RegExp(r'gjendj|stok|stock|sasi|\bqty\b|quantity|kolicin|zalih')),
  ('unit', RegExp(r'njesi|\bnjm|\bnj m\b|\bunit|\bjm\b|\bmj\b|matese')),
  ('category', RegExp(r'kategor|categor|\bgrup|\bgroup|departament')),
  ('name', RegExp(r'\bemri|\bemer|artik|produkt|product|pershkrim|\bname\b|descri|naziv|\bmalli?\b|\bitem\b')),
];

/// «Çmimi me TVSH» është çmim, jo normë.
String? _field(Object? head) {
  final h = plain(head).replaceFirst(RegExp(r' (me|pa|with|without|bez|sa) (tvsh|vat|pdv)$'), '');
  if (h.isEmpty || h.length > 60) return null;
  return _heads.where((x) => x.$2.hasMatch(h)).firstOrNull?.$1;
}

/// Si lexohet një fletë: ku fillojnë produktet dhe çka është secila kolonë.
class ImportMap {
  ImportMap({required this.start, required this.cols, this.dot = false, this.saleNet = false, this.costNet = false});
  int start;
  List<String?> cols;

  /// Pika është presje dhjetore: 1.250 = 1,25. Përndryshe ndan mijëshet.
  bool dot, saleNet, costNet;
  int? at(String f) => switch (cols.indexOf(f)) { -1 => null, final i => i };

  void choose(int col, String? f) {
    for (var i = 0; i < cols.length; i++) {
      if (cols[i] == f) cols[i] = null;
    }
    cols[col] = f;
  }

  Map<String, dynamic> json() => {'start': start, 'cols': cols, 'dot': dot, 'saleNet': saleNet, 'costNet': costNet};
  static ImportMap? of(Object? d, int width) {
    if (d is! Map || d['cols'] is! List || (d['cols'] as List).length != width || d['start'] is! int) return null;
    return ImportMap(start: d['start'] as int, cols: [for (final c in d['cols'] as List) kFields.containsKey(c) ? c as String : null], dot: d['dot'] == true, saleNet: d['saleNet'] == true, costNet: d['costNet'] == true);
  }
}

int _filled(List<Object?> r) => r.where((c) => cellText(c).isNotEmpty).length;
bool _letters(Object? c) => c is! num && RegExp(r'\p{L}{2}', unicode: true).hasMatch(cellText(c));

/// Rreshti i titujve: ai ku njihen më shumë emra kolonash.
int? headRow(Sheet s) {
  int? best;
  var top = 1;
  for (var i = 0; i < s.rows.length && i < 60; i++) {
    final n = {for (final c in s.rows[i]) if (c is! num) _field(c)}.where((f) => f != null && f != '').length;
    if (n > top) (best, top) = (i, n);
  }
  return best;
}

/// E njeh të njëjtin format herën tjetër: titujt e kolonave, ose vetëm numri i tyre kur nuk ka tituj.
String formatKey(Sheet s) => 'import:${s.width}:${headRow(s) == null ? '' : s.rows[headRow(s)!].map(plain).join('|')}';

ImportMap guess(Sheet s) {
  final head = headRow(s), w = s.width;
  var start = head == null ? 0 : head + 1;
  if (head == null) {
    // Pa tituj: produktet nisin ku rreshtat fillojnë t'i ngjajnë njëri-tjetrit, me tekst dhe me numër.
    bool like(int i) => i < s.rows.length && _filled(s.rows[i]) >= 2 && s.rows[i].any(_letters) && s.rows[i].any((c) => readNumber(c, dot: false) != null);
    for (var i = 0; i < s.rows.length && i < 60; i++) {
      if (like(i) && (like(i + 1) || i + 1 >= s.rows.length)) {
        start = i;
        break;
      }
    }
  }
  while (start < s.rows.length && _filled(s.rows[start]) == 0) {
    start++;
  }
  final cols = List<String?>.filled(w, null), known = <int>{};
  if (head != null) {
    for (final (i, c) in s.rows[head].indexed) {
      final f = _field(c);
      if (f == null) continue;
      known.add(i);
      if (f != '' && !cols.contains(f)) cols[i] = f;
    }
  }
  final sample = s.rows.skip(start).where((r) => _filled(r) > 1).take(300).toList();
  List<Object?> col(int i) => [for (final r in sample) if (i < r.length && cellText(r[i]).isNotEmpty) r[i]];
  double share(List<Object?> v, bool Function(Object?) f) => v.isEmpty ? 0 : v.where(f).length / v.length;
  if (!cols.contains('barcode')) {
    // Edhe kolona «Kodi» është barkod kur ka 8 deri 14 shifra.
    for (var i = 0; i < w; i++) {
      if (cols[i] == null && share(col(i), (c) => RegExp(r'^\d{8,14}$').hasMatch(cellText(c))) > .6) {
        cols[i] = 'barcode';
        break;
      }
    }
  }
  if (!cols.contains('name')) {
    var best = -1, score = 0.0;
    for (var i = 0; i < w; i++) {
      final v = col(i);
      if (cols[i] != null || share(v, _letters) < .7) continue;
      // Emri është tekst i gjatë që nuk përsëritet; kategoria dhe njësia përsëriten.
      final x = v.map(cellText).toSet().length / v.length * v.fold(0, (a, c) => a + cellText(c).length.clamp(0, 40)) / v.length;
      if (x > score) (best, score) = (i, x);
    }
    if (best >= 0) cols[best] = 'name';
  }
  final m = ImportMap(start: start, cols: cols);
  if (!cols.contains('salePrice')) {
    bool priced(Object? c) => switch (readNumber(c, dot: true)) { null => false, final n => n > 0 && n < 10000 && n != n.roundToDouble() };
    final p = [for (var i = 0; i < w; i++) if (cols[i] == null && !known.contains(i) && share(col(i), priced) > .5) i];
    double avg(int i) => col(i).fold(0.0, (a, c) => a + (readNumber(c, dot: true) ?? 0)) / col(i).length;
    if (p.isNotEmpty) {
      p.sort((a, b) => avg(b).compareTo(avg(a)));
      cols[p.first] = 'salePrice';
      if (p.length == 2 && !cols.contains('costPrice')) cols[p.last] = 'costPrice';
    }
  }
  m.dot = usesDot(s, m) ?? false;
  if (head != null) {
    bool net(String f) => m.at(f) != null && RegExp(r'\bpa tvsh|without vat|bez pdv|\bneto\b').hasMatch(plain(s.rows[head].elementAtOrNull(m.at(f)!)));
    m
      ..saleNet = net('salePrice')
      ..costNet = net('costPrice');
  }
  return m;
}

/// A është pika presje dhjetore në këtë skedar? null kur nga të dhënat nuk dihet, p.sh. vetëm «1.250».
bool? usesDot(Sheet s, ImportMap m) {
  var dot = 0, comma = 0, unsure = false;
  for (final f in _numbers) {
    final i = m.at(f);
    if (i == null) continue;
    for (final r in s.rows.skip(m.start)) {
      final t = i < r.length && r[i] is! num ? cellText(r[i]).replaceAll(RegExp(r'[^\d.,]'), '') : '';
      if (RegExp(r'^\d{1,3}[.,]\d{3}$').hasMatch(t) && !t.startsWith('0')) {
        unsure = true;
      } else if (RegExp(r'\.\d+$').hasMatch(t) && '.'.allMatches(t).length == 1) {
        dot++;
      } else if (RegExp(r',\d+$').hasMatch(t) && ','.allMatches(t).length == 1) {
        comma++;
      }
    }
  }
  if (dot == 0 && comma == 0) return unsure ? null : false;
  return dot > comma;
}

/// Numri i një qelize. [dot] vendos vetëm për «1.250» dhe «1,250»; të tjerat kuptohen vetë.
double? readNumber(Object? c, {required bool dot}) {
  if (c is num) return c.toDouble();
  var t = cellText(c).toLowerCase().replaceAll(RegExp(r"€|eur\w*|lek\w*|%|[\s']"), '');
  if (!RegExp(r'^-?[\d.,]*\d[\d.,]*$').hasMatch(t)) return null;
  final p = t.lastIndexOf('.'), k = t.lastIndexOf(',');
  if (p >= 0 && k >= 0) {
    t = p > k ? t.replaceAll(',', '') : t.replaceAll('.', '').replaceAll(',', '.');
  } else if (p >= 0 || k >= 0) {
    final mark = p >= 0 ? '.' : ',', groups = RegExp('^-?[1-9]\\d{0,2}(\\$mark\\d{3})+\$').hasMatch(t);
    if (groups && (mark.allMatches(t).length > 1 || (mark == '.') != dot)) {
      t = t.replaceAll(mark, '');
    } else {
      t = t.replaceAll(',', '.');
    }
  }
  return double.tryParse(t);
}

const _units = {'cop': 'copë', 'cope': 'copë', 'cp': 'copë', 'pcs': 'copë', 'pc': 'copë', 'piece': 'copë', 'kom': 'copë', 'ks': 'copë', 'kilogram': 'kg', 'kilogrami': 'kg', 'kgr': 'kg', 'lit': 'l', 'liter': 'l', 'litra': 'l', 'litri': 'l', 'lt': 'l', 'pako': 'pako', 'pak': 'pako', 'paket': 'pako', 'm': 'm', 'meter': 'm'};

/// Një rresht i skedarit pas leximit.
class ImportLine {
  ImportLine(this.row, this.data);

  /// Numri i rreshtit në skedar, si e sheh përdoruesi.
  final int row;
  final Map<String, dynamic> data;

  /// Produkti që ekziston; null kur është i ri.
  J? old;
  String? error;
  final notes = <String>[];
  List<String> get codes => (data['barcodes'] as List).cast<String>();
}

class ImportResult {
  ImportResult(this.lines, this.skipped);
  final List<ImportLine> lines;

  /// Rreshtat që nuk janë produkte: bosh, totale, tituj grupesh.
  final int skipped;
  List<ImportLine> get good => [for (final l in lines) if (l.error == null) l];
  List<ImportLine> get bad => [for (final l in lines) if (l.error != null) l];
}

/// Lexon fletën sipas [m] dhe e krahason me produktet që ekzistojnë. [fixes] janë rregullimet me dorë, sipas rreshtit.
ImportResult readImport(Sheet s, ImportMap m, List<J> products, {required double vat, Map<int, Map<String, String>> fixes = const {}, Set<int> without = const {}}) {
  final byCode = {for (final p in products) for (final b in p.ss('barcodes')) b: p}, byName = <String, J>{};
  for (final p in products) {
    byName.putIfAbsent(p.s('name').trim().toLowerCase(), () => p);
  }
  final head = m.start > 0 ? s.rows.take(m.start).lastWhere((r) => _filled(r) > 0, orElse: () => const []).map(plain).join('|') : '';
  final lines = <ImportLine>[], codes = <String, int>{}, names = <String, int>{}, ids = <String, int>{};
  final rates = [for (final r in s.rows.skip(m.start)) if (m.at('vatRate') case final i? when i < r.length) readNumber(r[i], dot: true)].nonNulls;
  // Excel i ruan përqindjet si 0,18.
  final share = rates.isNotEmpty && rates.every((r) => r <= 1) && rates.any((r) => r > 0);
  var skipped = 0;
  for (var n = m.start; n < s.rows.length; n++) {
    final r = s.rows[n], fix = fixes[n + 1];
    Object? cell(String f) => fix?[f] ?? switch (m.at(f)) { null => null, final i => i < r.length ? r[i] : null };
    String text(String f) => cellText(cell(f));
    final first = r.map(plain).where((x) => x.isNotEmpty).firstOrNull ?? '';
    if (without.contains(n + 1) || fix == null && (_filled(r) < 2 || (RegExp(r'^(totali?|gjithsej|shuma|subtotal|ukupno|faqja|page)\b').hasMatch(first) && text('barcode').isEmpty) || (head.isNotEmpty && r.map(plain).join('|') == head))) {
      skipped++;
      continue;
    }
    final d = <String, dynamic>{}, l = ImportLine(n + 1, d), name = text('name'), code = text('barcode');
    void bad(String why) => l.error ??= why;
    double? number(String f) {
      final c = cell(f);
      if (cellText(c).isEmpty || cellText(c) == '-') return null;
      final v = readNumber(c, dot: m.dot);
      if (v == null || v.abs() > 9999999) l.notes.add('${kFields[f]}: «${cellText(c)}» nuk u kuptua');
      return v == null || v.abs() > 9999999 ? null : v;
    }

    lines.add(l);
    d['barcodes'] = [...{for (final x in code.split(RegExp(r'[,;/|\s]+'))) if (x.isNotEmpty && !RegExp(r'^[0\-.]*$').hasMatch(x)) x.replaceFirst(RegExp(r'\.0+$'), '')}];
    if (RegExp(r'\de\+?\d', caseSensitive: false).hasMatch(code) && RegExp(r'^[\d.,e+ ]+$', caseSensitive: false).hasMatch(code)) {
      bad('Barkodi «$code» është prishur nga Excel: mungojnë shifrat e fundit');
    } else if (l.codes.any((x) => x.length > 40)) {
      bad('Barkodi është shumë i gjatë');
    }
    d['name'] = name;
    l.old = [for (final c in l.codes) ...[?byCode[c], if (twinCode(c) case final t?) ?byCode[t]]].firstOrNull;
    if (l.old == null && name.isNotEmpty) {
      // Pa barkod produkti njihet nga emri; edhe kur ai këtu ende nuk ka barkod.
      final p = byName[name.toLowerCase()];
      if (p != null && (l.codes.isEmpty || p.ss('barcodes').isEmpty)) l.old = p;
    }
    final isNew = l.old == null;
    if (name.isEmpty && isNew) bad('Mungon emri');
    if (name.length > 160) bad('Emri është më i gjatë se 160 shkronja');
    final rate = number('vatRate'), v = rate == null ? null : (share ? rate * 100 : rate);
    if (v != null && (v < 0 || v > 100)) l.notes.add('TVSH-ja ${qty(v)}% nuk u mor');
    d['vatRate'] = v == null || v < 0 || v > 100 ? null : (v * 100).round() / 100;
    final used = (d['vatRate'] as double?) ?? l.old?.nn('vatRate') ?? vat;
    double gross(double x, bool net) => net ? x * (1 + used / 100) : x;
    final sale = number('salePrice');
    if (sale == null && m.at('salePrice') != null && text('salePrice').isNotEmpty) {
      bad('Çmimi i shitjes «${text('salePrice')}» nuk është numër');
    } else if (sale == null && isNew) {
      bad('Mungon çmimi i shitjes');
    } else if (sale != null && sale < 0) {
      bad('Çmimi i shitjes është nën zero');
    }
    d['salePrice'] = sale == null ? null : (gross(sale, m.saleNet) * 100 + 1e-7).round() / 100;
    if (sale == 0) l.notes.add('Çmimi i shitjes është 0');
    final cost = number('costPrice');
    d['costPrice'] = cost == null || cost < 0 ? null : (gross(cost, m.costNet) * 10000 + 1e-7).round() / 10000;
    if (d['salePrice'] case final double s? when d['costPrice'] != null && s > 0 && s < (d['costPrice'] as double)) l.notes.add('Shitja ${money(s)} është nën blerjen ${money(d['costPrice'] as double)}');
    final stock = number('stock');
    if (stock != null && stock < 0) l.notes.add('Stoku ${qty(stock)} u mor si 0');
    d['stock'] = stock == null ? null : round3(stock < 0 ? 0 : stock);
    d['minStock'] = switch (number('minStock')) { null => null, final x => round3(x < 0 ? 0 : x) };
    final unit = text('unit'), u = _units[plain(unit)] ?? unit.toLowerCase();
    d['unit'] = u.isEmpty ? null : u.length > 12 ? u.substring(0, 12) : u;
    final cat = text('category');
    d['category'] = cat.isEmpty ? null : cat.length > 80 ? cat.substring(0, 80) : cat;
    for (final c in l.codes) {
      if (codes[c] case final at?) bad('Barkodi $c përsëritet: është edhe te rreshti $at');
      codes.putIfAbsent(c, () => n + 1);
    }
    if (l.codes.isEmpty && name.isNotEmpty) {
      if (names[name.toLowerCase()] case final at?) bad('Emri përsëritet pa barkod: është edhe te rreshti $at');
      names.putIfAbsent(name.toLowerCase(), () => n + 1);
    }
    if (l.old case final o?) {
      if (ids[o.s('id')] case final at?) bad('I përket të njëjtit produkt si rreshti $at');
      ids.putIfAbsent(o.s('id'), () => n + 1);
      d['productId'] = o.s('id');
    }
  }
  return ImportResult(lines, skipped);
}

import 'dart:math';

import 'import.dart' show plain, readNumber;
import 'json.dart';
import 'money.dart';

/// Një fjalë e faturës me vendin e saj: mesi i skajit të majtë, mesi i skajit të djathtë dhe lartësia.
/// Vjen njësoj nga PDF-ja dhe nga fotoja; pjesa tjetër nuk e di se nga erdhi.
class Word {
  Word(this.text, this.x0, this.y0, this.x1, this.y1, this.h, {this.page = 0, this.sure = 1});
  final String text;
  final double x0, y0, x1, y1, h, sure;
  final int page;
}

/// Një rresht i faturës pas leximit. Çmimi dhe vlera janë si në faturë, me ose pa TVSH.
class InvoiceRow {
  InvoiceRow({required this.name, this.code = '', this.barcode = '', this.unit = '', this.qty, this.price, this.off = 0, this.vat, this.value, this.page = 0, this.top = 0, this.bottom = 0});
  String name, code, barcode, unit;
  double? qty, price, vat, value;

  /// Rabati në përqindje.
  double off;
  final int page;
  final double top, bottom;

  /// Matematika e rreshtit del. Përndryshe rreshti është i kuq dhe e kontrollon njeriu.
  bool ok = false;

  /// Një shifër mungonte dhe u llogarit nga të tjerat.
  String? guessed;
}

class Invoice {
  final rows = <InvoiceRow>[];
  String number = '', date = '', due = '';

  /// Totali i shkruar në faturë, kur u gjet.
  double? total;

  /// Çmimet janë pa TVSH.
  bool net = false;

  /// Numrat fiskalë në faturë; njëri është i distributorit.
  final taxes = <String>[];

  /// Teksti i rreshtave mbi tabelë, për emrin e distributorit.
  String head = '';
  double get sum => rows.fold(0.0, (a, r) => a + (r.value ?? 0));

  /// Shuma e rreshtave jep totalin e faturës, me ose pa TVSH.
  bool get adds => total != null && _totals.any((t) => (t - total!).abs() < .02 + rows.length * .0051);
  List<double> get _totals {
    double plus(double Function(InvoiceRow) f) => rows.fold(0.0, (a, r) => a + (r.value ?? 0) * f(r));
    return [plus((_) => 1), if (net) plus((r) => 1 + (r.vat ?? 18) / 100)];
  }
}

/* ── Rreshtat ── */

/// Fjalët e një rreshti nga e majta djathtas, duke ndjekur pjerrësinë e letrës.
List<List<Word>> lines(List<Word> words) {
  final out = <List<Word>>[];
  for (final page in {for (final w in words) w.page}.toList()..sort()) {
    final l = [for (final w in words) if (w.page == page) w]..sort((a, b) => a.x0.compareTo(b.x0));
    if (l.isEmpty) continue;
    final long = [for (final w in l) if (w.x1 - w.x0 > w.h * 2.5) (w.y1 - w.y0) / (w.x1 - w.x0)]..sort(), tilt = long.isEmpty ? 0.0 : long[long.length ~/ 2];
    // Në PDF lartësitë janë të sakta: gjysma e një emri në dy rreshta nuk është në vijë me numrat.
    final slack = l.every((w) => w.y0 == w.y1) ? .3 : .55;
    final tracks = <List<Word>>[];
    // Pjerrësia e rreshtit nga fjalët e fundit: letra e përkulur nuk është vijë e drejtë.
    double slope(List<Word> t) {
      final b = t.last;
      for (final a in t.reversed.skip(1)) {
        if (b.x1 - a.x0 > b.h * 12) return (((b.y1 - a.y0) / (b.x1 - a.x0)) + tilt) / 2;
      }
      return b.x1 - t.first.x0 > b.h * 6 ? ((b.y1 - t.first.y0) / (b.x1 - t.first.x0) + tilt) / 2 : tilt;
    }

    for (final w in l) {
      List<Word>? best;
      var off = double.infinity;
      for (final t in tracks) {
        final p = t.last;
        if (w.x0 < p.x1 - min(w.h, p.h) * .4) continue;
        final e = (w.y0 - (p.y1 + slope(t) * (w.x0 - p.x1))).abs();
        if (e < slack * min(w.h, p.h * 1.6) && e < off) (best, off) = (t, e);
      }
      best == null ? tracks.add([w]) : best.add(w);
    }
    tracks.sort((a, b) => (a.first.y0 - a.first.x0 * tilt).compareTo(b.first.y0 - b.first.x0 * tilt));
    out.addAll(tracks);
  }
  return out;
}

/// Një qelizë: një numër i vetëm, ose disa fjalë pranë njëra-tjetrës.
class _Cell {
  _Cell(Word w) : words = [w];
  final List<Word> words;
  double get x0 => words.first.x0;
  double get x1 => words.last.x1;
  double get y => (words.first.y0 + words.last.y1) / 2;
  String get text => words.map((w) => w.text).join(' ');
  double? get number => words.length == 1 ? _number(words.first.text) : null;
}

/// «,» dhe «.» pas numrit janë zhurmë; «O» dhe «l» brenda një numri janë 0 dhe 1.
double? _number(String s) {
  // «8,» është numër i prerë: më mirë mungon sesa të jetë 8.
  if (RegExp(r'\d[.,]$').hasMatch(s)) return null;
  var t = s.replaceAll(RegExp(r'^[|\[\](]+|[|\[\]);:.,]+$'), '');
  if (RegExp(r'\d').hasMatch(t) && RegExp(r'^[\dOolI.,%€-]+$').hasMatch(t)) t = t.replaceAll(RegExp('[Oo]'), '0').replaceAll(RegExp('[lI]'), '1');
  if (t.startsWith('0') && RegExp(r'^\d{3,}$').hasMatch(t)) return null; // kod, jo sasi
  return readNumber(t, dot: _dot);
}

bool _dot = false;
final _wordy = RegExp(r'\p{L}', unicode: true);

List<_Cell> _cells(List<Word> line) {
  final out = <_Cell>[];
  for (var w in line) {
    // Shkrimi me shkronja të gjera e ndan numrin pas presjes: «8,» «94».
    if (out.lastOrNull?.words.last case final b? when RegExp(r'^[\d.]*\d[.,]$').hasMatch(b.text) && RegExp(r'^\d{2,4}[€%]?$').hasMatch(w.text) && w.x0 - b.x1 < w.h * .9) {
      w = Word(b.text + w.text, b.x0, b.y0, w.x1, w.y1, max(b.h, w.h), page: w.page, sure: min(b.sure, w.sure));
      out.last.words.removeLast();
      if (out.last.words.isEmpty) out.removeLast();
      out.add(_Cell(w));
      continue;
    }
    final p = out.lastOrNull, gap = p == null ? double.infinity : w.x0 - p.x1;
    final text = p != null && (p.words.length > 1 || _wordy.hasMatch(p.text));
    // «Miell tip 500 25kg»: numri pranë fjalëve është pjesë e emrit.
    if (p != null && text && gap < w.h * .75 && !(p.words.length == 1 && RegExp(r'^\d{8,14}$').hasMatch(p.text))) {
      p.words.add(w);
    } else {
      out.add(_Cell(w));
    }
  }
  return out;
}

/* ── Kolonat ── */

const _kinds = {
  'q': r'^(sasi|sas\b|qty|quantity|kol\b|kolicin|cope\b)',
  'v': r'^(vler|shum|total|amount|iznos|gjithsej)',
  'r': r'^(rab|zbrit|disc|popust)',
  't': r'^(tvsh|vat|pdv)',
  'p': r'^(cmim|cm\b|price|cena|cijena)',
};
String? _kind(String head) {
  final h = plain(head);
  return _kinds.entries.where((e) => RegExp(e.value).hasMatch(h)).firstOrNull?.key;
}

/// Si lidhen kolonat: sasia, çmimi, vlera, dhe kur ka, rabati e TVSH-ja.
class _Shape {
  _Shape(this.q, this.p, this.v, [this.r, this.t]);
  final int q, p, v;
  final int? r, t;
  double score = 0;
  List<int> get used => [q, p, v, ?r, ?t];
  double? expect(double? Function(int) at) {
    final a = at(q), b = at(p), d = r == null ? 0.0 : at(r!), e = t == null ? 0.0 : at(t!);
    return a == null || b == null || d == null || e == null || d.abs() > 100 || e > 100 || e < 0 ? null : a * b * (1 - d.abs() / 100) * (1 + e / 100);
  }
}

/// Vlera është e rrumbullakuar në cent, kurse çmimi mund të jetë i rrumbullakuar vetë.
bool _same(double a, double b, [double slack = 0]) => (a - b).abs() < .0151 + slack;

Invoice readInvoice(List<Word> words) {
  final inv = Invoice();
  _dot = _usesDot(words);
  final all = _joined([for (final l in lines(words)) _cells(l)]);
  // Rreshtat që mund të jenë produkte: tekst dhe së paku dy numra.
  bool listed(List<_Cell> l) => l.where((c) => c.number != null).length >= 2 && l.any((c) => _wordy.hasMatch(c.text));
  // Titujt: rreshti ku njihen më shumë kolona. Çka është mbi të (adresa, telefoni) nuk është produkt.
  // Titujt e gjatë zënë dy ose tri rreshta: «Çmimi» / «pa TVSH».
  var titled = 0, titles = -1, from = -1;
  Set<String> kinds(List<_Cell> l) => {for (final c in l) if (c.number == null) for (final w in [c.text, ...c.words.map((w) => w.text)]) ?_kind(w)};
  for (var i = 0; i < all.length; i++) {
    if (listed(all[i])) continue;
    var last = i;
    final k = kinds(all[i]);
    if (k.isEmpty) continue;
    while (last + 1 < all.length && last < i + 3 && !listed(all[last + 1]) && all[last + 1].first.words.first.page == all[i].first.words.first.page && _drop(all[last], all[last + 1]) < 1.7) {
      k.addAll(kinds(all[++last]));
    }
    if (k.length > titled && all.skip(last + 1).take(4).any(listed)) (titled, titles, from) = (k.length, last, i);
  }
  if (titled < 2) titles = from = -1;
  final body = [for (final (i, l) in all.indexed) if (listed(l) && i > titles) l];
  if (body.isEmpty) return _head(inv, all, 0);

  // Kolonat e numrave: skaji i djathtë i numrave të njëpasnjëshëm bie pothuajse në një vijë.
  final columns = <_Column>[];
  for (final l in body) {
    for (final c in l.where((c) => c.number != null || RegExp(r'^\d{3,}$').hasMatch(c.text))) {
      final h = c.words.first.h;
      _Column? best;
      var off = h * 1.3;
      for (final k in columns.where((k) => k.page == c.words.first.page)) {
        final e = min((k.right(c.y) - c.x1).abs(), min((k.left(c.y) - c.x0).abs(), (k.middle(c.y) - (c.x0 + c.x1) / 2).abs()) * 1.15);
        if (e < off) (best, off) = (k, e);
      }
      best == null ? columns.add(_Column(c)) : best.add(c);
    }
  }
  final pages = {for (final k in columns) k.page};
  // Në faqet e tjera kolonat janë të njëjtat; lidhen sipas radhës së tyre.
  final first = pages.reduce(min);
  List<_Column> of(int page) => [for (final k in columns) if (k.page == page && k.cells.length >= max(2, body.where((l) => l.first.words.first.page == page).length * .3)) k]..sort((a, b) => a.right(a.cells.first.y).compareTo(b.right(b.cells.first.y)));
  var main = of(first);
  if (main.length < 2) main = [for (final k in columns) if (k.page == first) k]..sort((a, b) => a.right(a.cells.first.y).compareTo(b.right(b.cells.first.y)));
  final order = {for (final p in pages) p: p == first ? main : of(p)};
  int? column(_Cell c) {
    final l = order[c.words.first.page] ?? const [];
    int? best;
    var off = c.words.first.h * 1.7;
    for (final (i, k) in l.indexed) {
      final e = min((k.right(c.y) - c.x1).abs(), min((k.left(c.y) - c.x0).abs(), (k.middle(c.y) - (c.x0 + c.x1) / 2).abs()) * 1.15);
      if (e < off) (best, off) = (i, e);
    }
    return best;
  }

  final n = main.length;
  List<double?> values(List<_Cell> l) {
    final v = List<double?>.filled(n, null);
    for (final c in l) {
      if (c.number case final x?) {
        if (column(c) case final i? when i < n) v[i] ??= x;
      }
    }
    return v;
  }

  final table = [for (final l in body) values(l)];
  final heads = List<String?>.filled(n, null);
  if (titles >= 0) {
    for (final c in all.sublist(from, titles + 1).expand((l) => l)) {
      final k = _kind(c.text) ?? c.words.map((w) => _kind(w.text)).nonNulls.firstOrNull;
      if (k == null) continue;
      final i = main.indexed.fold<(int, double)>((-1, c.words.first.h * 6), (a, k) => switch (min((k.$2.right(c.y) - c.x1).abs(), (k.$2.middle(c.y) - (c.x0 + c.x1) / 2).abs())) { final e when e < a.$2 => (k.$1, e), _ => a }).$1;
      if (i >= 0) heads[i] ??= k;
    }
  }

  _Shape? shape;
  void test(_Shape s) {
    var hit = 0, seen = 0;
    for (final r in table) {
      final e = s.expect((i) => r[i]), v = r[s.v];
      if (e == null || v == null || v == 0) continue;
      seen++;
      if (_same(e, v)) hit++;
    }
    if (hit == 0 || seen < 2 && table.length > 1) return;
    // Titujt vendosin vetëm mes barazimeve që dalin njësoj; kolona e tepërt duhet ta meritojë vendin.
    s.score = hit + [(s.q, 'q'), (s.p, 'p'), (s.v, 'v'), if (s.r != null) (s.r!, 'r'), if (s.t != null) (s.t!, 't')].fold(0.0, (a, x) => a + (heads[x.$1] == x.$2 ? .3 : heads[x.$1] == null ? 0 : -.2)) - (s.used.length - 3) * .45;
    if (shape == null || s.score > shape!.score) shape = s;
  }

  for (var a = 0; a < n; a++) {
    for (var b = 0; b < n; b++) {
      for (var v = 0; v < n; v++) {
        if (a == b || a == v || b == v) continue;
        test(_Shape(a, b, v));
        for (var r = 0; r < n; r++) {
          if (r == a || r == b || r == v) continue;
          test(_Shape(a, b, v, r));
          test(_Shape(a, b, v, null, r));
          for (var t = 0; t < n; t++) {
            if (t != a && t != b && t != v && t != r) test(_Shape(a, b, v, r, t));
          }
        }
      }
    }
  }
  // Asnjë rresht nuk del: mbeten titujt, dhe gjithçka shihet e kuqe.
  if (shape == null && heads.contains('q') && heads.contains('p')) shape = _Shape(heads.indexOf('q'), heads.indexOf('p'), heads.contains('v') ? heads.indexOf('v') : heads.indexOf('p'));
  if (shape case final s?) {
    // a × b = b × a: cila është sasia? Titulli, pastaj numrat e plotë, pastaj ajo më majtas.
    List<double> col(int i) => [for (final r in table) ?r[i]];
    double whole(int i) => col(i).isEmpty ? 0 : col(i).where((x) => x == x.roundToDouble()).length / col(i).length;
    final told = heads[s.q] == 'q' || heads[s.p] == 'p' ? 1 : heads[s.q] == 'p' || heads[s.p] == 'q' ? -1 : 0;
    if (told < 0 || told == 0 && (whole(s.p) > whole(s.q) + .15 || (whole(s.p) - whole(s.q)).abs() <= .15 && s.p < s.q)) shape = _Shape(s.p, s.q, s.v, s.r, s.t)..score = s.score;
  }
  final s = shape;
  var firstRow = all.length;
  final names = _names(all, body, titles), read = <InvoiceRow, List<double?>>{};
  for (final (i, l) in all.indexed) {
    final text = l.where((c) => _wordy.hasMatch(c.text)).toList();
    if (i <= titles || !listed(l)) continue;
    if (_summary(l) && !(s != null && _fits(s, values(l)))) continue;
    final v = values(l), row = InvoiceRow(
      name: '', page: l.first.words.first.page, top: l.map((c) => c.words.first.y0 - c.words.first.h / 2).reduce(min), bottom: l.map((c) => c.words.last.y1 + c.words.last.h / 2).reduce(max),
    );
    for (final c in l) {
      for (final w in c.words) {
        if (RegExp(r'^\d{8}$|^\d{12,14}$').hasMatch(w.text) && row.barcode.isEmpty) row.barcode = w.text;
      }
    }
    final named = names[l] ?? const <_Cell>[], longest = named.where(l.contains).firstOrNull;
    row.name = named.map((c) => c.text).join(' ').replaceAll(row.barcode.isEmpty ? '\u0000' : row.barcode, '').replaceFirst(RegExp(r'^[\s|.\-:]+'), '').trim();
    for (final c in text) {
      if (c != longest && RegExp(r'^\p{L}{1,8}\.?$', unicode: true).hasMatch(c.text) && c.text.length > row.unit.length) row.unit = c.text.toLowerCase();
    }
    // Kodi i distributorit: numër a shenjë para emrit, që nuk është numri rendor.
    final before = l.takeWhile((c) => c != longest && (named.isEmpty || c.x0 < named.first.x0 - c.words.first.h)).where((c) => c.text != row.barcode && RegExp(r'^[\w\-/]*\d[\w\-/]*$').hasMatch(c.text) && c.text.length > 2 && !(s != null && s.used.contains(column(c)))).toList();
    if (before.isNotEmpty) row.code = before.last.text;
    if (s != null) {
      row
        ..qty = v[s.q]
        ..price = v[s.p]
        ..value = v[s.v]
        ..off = s.r == null ? 0 : v[s.r!]?.abs() ?? 0
        ..vat = s.t == null ? null : v[s.t!];
      final lost = [s.q, s.p, s.v].where((k) => v[k] == null).length, e = s.expect((k) => v[k]);
      row.ok = e != null && row.value != null && _same(e, row.value!);
      if (!row.ok && lost == 1 && (s.r == null || v[s.r!] != null) && (s.t == null || v[s.t!] != null)) _fill(row, s.t != null);
    }
    // Pa asnjë numër të kuptuar dhe pa emër nuk është produkt.
    if (row.name.length < 2 && row.barcode.isEmpty || s != null && row.qty == null && row.value == null) continue;
    if (inv.rows.isEmpty) firstRow = i;
    inv.rows.add(row);
    read[row] = v;
  }
  if (s != null) {
    final h = titles < 0 ? '' : all.sublist(from, titles + 1).expand((l) => l).map((c) => plain(c.text)).join(' ');
    inv.net = s.t != null || RegExp(r'\bpa\b.*tvsh|\bneto\b|without vat').hasMatch(h);
    // Kolona e TVSH-së që nuk hyn në llogari tregon vetëm normën.
    if (s.t == null) {
      for (final t in [for (final (i, h) in heads.indexed) if (h == 't' && !s.used.contains(i)) i]) {
        final rates = [for (final r in table) r[t]].nonNulls;
        if (rates.isEmpty || rates.any((x) => x < 0 || x > 27)) continue;
        for (final r in inv.rows) {
          r.vat = read[r]![t];
        }
        break;
      }
    }
  }
  return _head(inv, all, firstRow);
}

/// Kur emri zë dy rreshta, numrat mbeten në mes të lartësisë, pa asnjë fjalë në vijë me ta: kthehen te rreshti i tyre.
List<List<_Cell>> _joined(List<List<_Cell>> all) {
  int numbers(List<_Cell> l) => l.where((c) => c.number != null).length;
  final out = [...all];
  for (final l in all) {
    if (numbers(l) < 2 || l.any((c) => _wordy.hasMatch(c.text))) continue;
    final i = out.indexOf(l);
    final near = [for (final k in [i - 1, i + 1]) if (k >= 0 && k < out.length && out[k].first.words.first.page == l.first.words.first.page && numbers(out[k]) < 2 && out[k].any((c) => _wordy.hasMatch(c.text)) && !_summary(out[k]) && _drop(l, out[k]) < 1.1) out[k]];
    if (near.isEmpty) continue;
    final to = near.reduce((a, b) => _drop(l, a) <= _drop(l, b) ? a : b);
    out[out.indexOf(to)] = [...to, ...l]..sort((a, b) => a.x0.compareTo(b.x0));
    out.remove(l);
  }
  return out;
}

/// Sa lartësi shkronjash larg është rreshti tjetër.
double _drop(List<_Cell> a, List<_Cell> b) => (b.first.y - a.first.y).abs() / a.first.words.first.h;

int _letters(_Cell c) => _wordy.allMatches(c.text).length;
final _units = RegExp(r'^(s?cope|cop|kg|l|lit|pako|pak|kart|karton|kom|pcs|set|kuti)$');

/// Emri i çdo rreshti: qeliza në kolonën e emrave, bashkë me pjesët e saj mbi dhe nën rresht.
Map<List<_Cell>, List<_Cell>> _names(List<List<_Cell>> all, List<List<_Cell>> body, int titles) {
  bool text(_Cell c) => _letters(c) > 0 && c.number == null && !_units.hasMatch(plain(c.text));
  // Kolona e emrave është ajo me më shumë shkronja.
  final columns = <_Column>[], loose = <_Cell>[for (final (i, l) in all.indexed) if (i > titles && !body.contains(l) && l.where((c) => c.number != null).length < 2 && !_summary(l)) ...l.where((c) => text(c) || RegExp(r'^\d+([.,]\d+)?%$').hasMatch(c.text))];
  void put(_Cell c) {
    final h = c.words.first.h, k = columns.where((k) => k.page == c.words.first.page && (k.left(c.y) - c.x0).abs() < h * 1.5).firstOrNull;
    k == null ? columns.add(_Column(c)) : k.add(c);
  }

  for (final l in body) {
    l.where(text).forEach(put);
  }
  if (columns.isEmpty) loose.forEach(put);
  final near = [for (final c in loose) if (body.any((l) => l.first.words.first.page == c.words.first.page && (l.first.y - c.y).abs() < c.words.first.h * 1.6)) c];
  near.forEach(put);
  int size(_Column k) => k.cells.fold(0, (a, c) => a + _letters(c));
  final best = <int, _Column>{};
  for (final k in columns) {
    if (best[k.page] == null || size(k) > size(best[k.page]!)) best[k.page] = k;
  }
  final out = <List<_Cell>, List<_Cell>>{};
  for (final l in body) {
    final k = best[l.first.words.first.page], own = l.where(text).toList();
    // Emri i lexuar pak më majtas ose më djathtas: merret qeliza më e gjatë.
    final at = own.where((c) => k != null && k.cells.contains(c)).firstOrNull ?? (own.isEmpty ? null : own.reduce((a, b) => _letters(a) >= _letters(b) ? a : b));
    if (at != null && (k == null || k.cells.contains(at) || _letters(at) > 5)) out[l] = [at];
  }
  for (final c in near) {
    if (!(best[c.words.first.page]?.cells.contains(c) ?? false)) continue;
    // Në lartësinë e vetë emrit, që letra e pjerrët të mos e japë te rreshti i gabuar.
    double off(List<_Cell> l) => ((out[l]?.first ?? l.first).y - c.y).abs();
    final l = body.where((l) => l.first.words.first.page == c.words.first.page).reduce((a, b) => off(a) <= off(b) ? a : b);
    if (off(l) < c.words.first.h * 1.6) (out[l] ??= []).add(c);
  }
  for (final l in out.values) {
    l.sort((a, b) => a.y.compareTo(b.y));
  }
  return out;
}

bool _fits(_Shape s, List<double?> v) => switch (s.expect((i) => v[i])) { null => false, final e => v[s.v] != null && _same(e, v[s.v]!) };
bool _summary(List<_Cell> l) => RegExp(r'^(totali?|gjithsej|nentotali?|subtotal|shuma|per pagese|baza|tvsh|vat|pagesa|vlera|bartet|zbritja|rabati)\b').hasMatch(plain(l.where((c) => _wordy.hasMatch(c.text)).firstOrNull?.text ?? ''));

void _fill(InvoiceRow r, bool taxed) {
  final k = (1 - r.off / 100) * (taxed ? 1 + (r.vat ?? 0) / 100 : 1);
  if (r.value == null && r.qty != null && r.price != null) {
    r.value = (r.qty! * r.price! * k * 100).round() / 100;
    r.guessed = 'vlera';
  } else if (r.qty == null && (r.price ?? 0) > 0 && r.value != null) {
    final q = r.value! / r.price! / k, whole = q.roundToDouble();
    r.qty = (q - whole).abs() * r.price! < .011 && whole > 0 ? whole : round3(q);
    r.guessed = 'sasia';
  } else if (r.price == null && (r.qty ?? 0) > 0 && r.value != null) {
    r.price = (r.value! / r.qty! / k * 10000).round() / 10000;
    r.guessed = 'çmimi';
  }
}

/// Skaji i kolonës në lartësinë y: letra e fotografuar pjerrët i bën kolonat pak të pjerrëta.
class _Column {
  _Column(_Cell c) : cells = [c], page = c.words.first.page;
  final List<_Cell> cells;
  final int page;
  void add(_Cell c) => cells.add(c);
  double _at(double y, double Function(_Cell) f) {
    if (cells.length < 6) return f(cells.reduce((a, b) => (a.y - y).abs() < (b.y - y).abs() ? a : b));
    final near = ([...cells]..sort((a, b) => (a.y - y).abs().compareTo((b.y - y).abs()))).take(5).map(f).toList()..sort();
    return near[2];
  }

  double right(double y) => _at(y, (c) => c.x1);
  double left(double y) => _at(y, (c) => c.x0);
  double middle(double y) => _at(y, (c) => (c.x0 + c.x1) / 2);
}

bool _usesDot(List<Word> words) {
  var dot = 0, comma = 0;
  for (final w in words) {
    if (RegExp(r'^\d{1,6}\.\d{1,2}$|^\d{1,3}(,\d{3})+\.\d{2}$').hasMatch(w.text)) dot++;
    if (RegExp(r'^\d{1,6},\d{1,2}$|^\d{1,3}(\.\d{3})+,\d{2}$').hasMatch(w.text)) comma++;
  }
  return dot > comma;
}

/* ── Koka dhe fundi i faturës ── */

String? _day(String s) {
  final m = RegExp(r'\b(\d{1,2})[./-](\d{1,2})[./-](20\d\d|\d\d)\b').firstMatch(s), i = RegExp(r'\b(20\d\d)-(\d\d)-(\d\d)\b').firstMatch(s);
  final (y, mo, d) = i != null ? (int.parse(i[1]!), int.parse(i[2]!), int.parse(i[3]!)) : m != null ? (int.parse(m[3]!.length == 2 ? '20${m[3]}' : m[3]!), int.parse(m[2]!), int.parse(m[1]!)) : (0, 0, 0);
  return y == 0 || mo < 1 || mo > 12 || d < 1 || d > 31 ? null : '$y-${'$mo'.padLeft(2, '0')}-${'$d'.padLeft(2, '0')}';
}

Invoice _head(Invoice inv, List<List<_Cell>> all, int first) {
  final text = [for (final l in all) l.map((c) => c.text).join('  ')];
  inv.head = text.take(first).join('\n');
  for (final l in text) {
    for (final m in RegExp(r'(?<!\d)[678]\d{8}(?!\d)').allMatches(l.replaceAll(RegExp(r'(?<=\d) (?=\d{3}\b)'), ''))) {
      if (!inv.taxes.contains(m[0])) inv.taxes.add(m[0]!);
    }
  }
  final top = [...text.take(first), ...text.skip(max(first, text.length - 12))];
  String? near(RegExp k) {
    for (final l in top) {
      final m = k.firstMatch(l.toLowerCase());
      if (m != null) if (_day(l.substring(m.start)) case final d?) return d;
    }
    return null;
  }

  inv
    ..due = near(RegExp(r'afat|skad|valut|\bdue\b|dospij')) ?? ''
    ..date = [near(RegExp(r'dat[aeë]|date|fatur')), ...top.expand((l) => RegExp(r'\d{1,4}[./-]\d{1,2}[./-]\d{2,4}').allMatches(l).map((m) => _day(m[0]!)))].nonNulls.where((d) => d != inv.due).firstOrNull ?? inv.due;
  for (final l in text.take(max(first, 12))) {
    final m = RegExp(r'(?:fatur[eëa]?s?|invoice|faktur[ae]?)\s*(?:tatimore)?\s*(?:nr|no|num[eë]?r[i]?|#)?\s*[.:#°]*\s*([A-Za-z]{0,6}[\-/]?\d[\w\-/]*)', caseSensitive: false).firstMatch(l) ?? RegExp(r'(?:nr|numri)\s*[.:]*\s*(?:i)?\s*fatur\w*\s*[.:#]*\s*([A-Za-z]{0,6}[\-/]?\d[\w\-/]*)', caseSensitive: false).firstMatch(l);
    if (m != null && _day(m[1]!) == null) {
      inv.number = m[1]!;
      break;
    }
  }
  // Totali: shuma më e madhe pranë fjalës «total» ose «për pagesë», pas tabelës.
  for (final l in all.skip(first)) {
    if (!RegExp(r'total|gjithsej|per pagese|shuma').hasMatch(plain(l.map((c) => c.text).join(' ')))) continue;
    for (final c in l) {
      for (final w in c.words) {
        final v = _number(w.text);
        if (v != null && v > (inv.total ?? 0)) inv.total = v;
      }
    }
  }
  if (!inv.net && inv.total != null && inv.rows.isNotEmpty && !inv.adds) {
    // Rreshtat japin totalin vetëm pasi t'u shtohet TVSH-ja: çmimet janë pa të.
    for (final rate in [18.0, 8.0]) {
      if ((inv.sum * (1 + rate / 100) - inv.total!).abs() < .02 + inv.rows.length * .0051) {
        inv.net = true;
        for (final r in inv.rows) {
          r.vat ??= rate;
        }
      }
    }
  }
  return inv;
}

/* ── Lidhja me produktet ── */

/// Emri i shkruar në faturë, si çelës: «COCA-COLA 1,5 L» dhe «coca cola 1.5l» janë njësoj.
String nameKey(String s) => plain(s.replaceAll(RegExp(r'(?<=\d)[.,](?=\d)'), 'p')).replaceAll(RegExp(r'(?<=\d) (?=(l|ml|cl|g|gr|kg|cope)\b)'), '');

/// Sa ngjajnë dy emra, 0 deri 1, sipas fjalëve dhe masës. Masa e ndryshme (0.5L, 1.5L) është produkt tjetër.
double alike(String a, String b) {
  final x = nameKey(a).split(' ').where((w) => w.isNotEmpty).toList(), y = nameKey(b).split(' ').where((w) => w.isNotEmpty).toList();
  if (x.isEmpty || y.isEmpty) return 0;
  final size = RegExp(r'^\d+(p\d+)?(l|ml|cl|g|gr|kg)$');
  final m = x.where(size.hasMatch).toSet(), n = y.where(size.hasMatch).toSet();
  if (m.isNotEmpty && n.isNotEmpty && m.intersection(n).isEmpty) return 0;
  double one(String w, List<String> l) => l.fold(0.0, (best, v) => max(best, w == v ? 1 : w.length > 2 && v.length > 2 && (v.startsWith(w) || w.startsWith(v)) ? .8 : w.length > 3 && _near(w, v) ? .8 : 0));
  double side(List<String> p, List<String> q) => p.fold(0.0, (a, w) => a + one(w, q) * w.length) / p.fold(0, (a, w) => a + w.length);
  return (side(x, y) + side(y, x)) / 2;
}

/// Një shkronjë e ndryshuar, e shtuar ose e humbur.
bool _near(String a, String b) {
  if ((a.length - b.length).abs() > 1) return false;
  var i = 0;
  while (i < a.length && i < b.length && a[i] == b[i]) {
    i++;
  }
  final x = a.substring(i), y = b.substring(i);
  return x.length == y.length ? x.isEmpty || x.substring(1) == y.substring(1) : x.length > y.length ? x.substring(1) == y : y.substring(1) == x;
}

/// Produkti që i përgjigjet rreshtit. [sure]: nga barkodi, kodi ose një lidhje e konfirmuar; përndryshe është propozim.
typedef Match = ({J? product, double factor, bool sure});

Match matchRow(InvoiceRow r, List<J> products, {List<J> known = const [], List<J> codes = const []}) {
  J? by(String id) => products.where((p) => p.s('id') == id).firstOrNull;
  final key = nameKey(r.name);
  final old = known.where((k) => k.s('name') == key).firstOrNull;
  final factor = old?.n('factor') ?? 1.0;
  if (old != null && by(old.s('productId')) != null) return (product: by(old.s('productId')), factor: factor, sure: true);
  if (r.barcode.isNotEmpty) {
    final p = products.where((p) => p.ss('barcodes').contains(r.barcode)).firstOrNull;
    if (p != null) return (product: p, factor: factor, sure: true);
  }
  if (r.code.isNotEmpty) {
    final c = codes.where((c) => c.s('supplierCode') == r.code).firstOrNull;
    if (c != null && by(c.s('productId')) != null) return (product: by(c.s('productId')), factor: factor, sure: true);
  }
  J? best;
  var top = .62, second = 0.0;
  for (final p in products) {
    final x = alike(r.name, p.s('name'));
    if (x > top) {
      (best, second, top) = (p, best == null ? 0 : top, x);
    } else {
      second = max(second, x);
    }
  }
  return (product: top - second < .04 && top < .97 ? null : best, factor: factor, sure: false);
}

/// Sa copë ka pakoja, kur shihet nga njësia ose emri: «karton», «6x1.5L», «x12».
int? packHint(InvoiceRow r) {
  final n = r.name.toLowerCase();
  final m = RegExp(r'\b(\d{1,3})\s*[x×*]\s*\d+(?:[.,]\d+)?\s*(?:l|ml|cl|g|gr|kg)\b').firstMatch(n) ?? RegExp(r'[x×*]\s?(\d{1,3})\b').firstMatch(n) ?? RegExp(r'\b(\d{1,3})/1\b').firstMatch(n);
  final k = m == null ? null : int.parse(m[1]!);
  if (k != null && k > 1) return k;
  return RegExp(r'^(kart|kt|pak|pk|set|kut|ctn|box|amb)').hasMatch(plain(r.unit)) ? 0 : null;
}

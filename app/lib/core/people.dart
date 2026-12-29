import 'import.dart';
import 'json.dart';
import 'message.dart';
import 'table.dart';
import 'tax.dart';

/// Klientët dhe distributorët nga një skedar: fushat që merren, sipas llojit.
const kPeople = {
  'customers': {'name': 'Emri', 'phone': 'Telefoni', 'debt': 'Borxhi', 'creditLimit': 'Limiti i borxhit', 'taxNumber': 'Nr. fiskal (NUI)', 'vatNumber': 'Nr. i TVSH-së', 'address': 'Adresa', 'note': 'Shënim'},
  'suppliers': {'name': 'Emri', 'phone': 'Telefoni', 'debt': 'Borxhi', 'contact': 'Personi kontaktues', 'taxNumber': 'Nr. fiskal (NUI)', 'vatNumber': 'Nr. i TVSH-së', 'address': 'Adresa', 'note': 'Shënim'},
};
const _sizes = {'name': 120, 'phone': 60, 'note': 300, 'contact': 120, 'address': 200, 'taxNumber': 20, 'vatNumber': 20};

final _heads = [
  ('creditLimit', RegExp(r'limit')), ('vatNumber', RegExp(r'tvsh|\bvat\b|\bpdv\b')), ('taxNumber', RegExp(r'fiskal|\bnui\b|\bnipt\b|\btax\b|\bpib\b|nr unik')),
  ('phone', RegExp(r'telef|\btel\b|\bcel\b|celular|mobil|phone|\bgsm\b')), ('debt', RegExp(r'borxh|detyr|saldo|balanc|balance|\bdebt\b|\bdug\b|mbet|obligim')),
  ('contact', RegExp(r'kontakt|contact|person')), ('address', RegExp(r'adres|address|qytet|vendi')), ('note', RegExp(r'shenim|koment|note|napomen')),
  ('name', RegExp(r'\bemri|\bemer|klient|bleres|distribut|furnit|firma|\bname\b|naziv|partner|subjekt|kompani|biznes')),
];

class PeopleMap {
  PeopleMap(this.start, this.cols, {this.dot = false});
  int start;
  List<String?> cols;
  bool dot;
  int? at(String f) => switch (cols.indexOf(f)) { -1 => null, final i => i };
  void choose(int col, String? f) {
    for (var i = 0; i < cols.length; i++) {
      if (cols[i] == f) cols[i] = null;
    }
    cols[col] = f;
  }
}

String? _field(Object? head, Map<String, String> fields) {
  final h = plain(head);
  return h.isEmpty || h.length > 60 ? null : _heads.where((x) => fields.containsKey(x.$1) && x.$2.hasMatch(h)).firstOrNull?.$1;
}

/// Titujt njihen nga emrat; pa tituj, emri është teksti i parë dhe borxhi numri i fundit.
PeopleMap guessPeople(Sheet s, String kind) {
  final fields = kPeople[kind]!, cols = List<String?>.filled(s.width, null);
  int? head;
  var top = 0;
  for (var i = 0; i < s.rows.length && i < 40; i++) {
    final n = {for (final c in s.rows[i]) if (c is! num) ?_field(c, fields)}.length;
    if (n > top) (head, top) = (i, n);
  }
  // Një fjalë e vetme e njohur mund të jetë emri i një firme, jo titull.
  if (head != null && top < 2 && s.rows[head].where((c) => cellText(c).isNotEmpty).length > 1) head = null;
  var start = head == null ? 0 : head + 1;
  if (head != null) {
    for (final (i, c) in s.rows[head].indexed) {
      final f = _field(c, fields);
      if (f != null && !cols.contains(f)) cols[i] = f;
    }
  }
  while (start < s.rows.length && s.rows[start].every((c) => cellText(c).isEmpty)) {
    start++;
  }
  final rows = s.rows.skip(start).take(200).toList();
  double share(int i, bool Function(Object?) f) {
    final v = [for (final r in rows) if (i < r.length && cellText(r[i]).isNotEmpty) r[i]];
    return v.isEmpty ? 0 : v.where(f).length / v.length;
  }

  if (!cols.contains('phone')) {
    for (var i = 0; i < s.width; i++) {
      if (cols[i] == null && share(i, (c) => RegExp(r'^(\+|00|0)\d{7,}|^4\d{7}$').hasMatch(cellText(c).replaceAll(RegExp(r'[\s/\-]'), '')) && phoneNumber(cellText(c)) != null) > .6) {
        cols[i] = 'phone';
        break;
      }
    }
  }
  if (!cols.contains('name')) {
    for (var i = 0; i < s.width; i++) {
      if (cols[i] == null && share(i, (c) => c is! num && RegExp(r'\p{L}{2}', unicode: true).hasMatch(cellText(c))) > .7) {
        cols[i] = 'name';
        break;
      }
    }
  }
  if (head == null && !cols.contains('debt')) {
    for (var i = s.width - 1; i >= 0; i--) {
      if (cols[i] == null && share(i, (c) => readNumber(c, dot: true) != null) > .7) {
        cols[i] = 'debt';
        break;
      }
    }
  }
  final m = PeopleMap(start, cols);
  m.dot = peopleDot(s, m) ?? false;
  return m;
}

/// Si te produktet: null kur «1.250» mund të jetë edhe njëra edhe tjetra.
bool? peopleDot(Sheet s, PeopleMap m) => usesDot(s, ImportMap(start: m.start, cols: [for (final c in m.cols) c == 'debt' ? 'salePrice' : c == 'creditLimit' ? 'costPrice' : null]));

class PeopleLine {
  PeopleLine(this.row, this.data);
  final int row;
  final Map<String, dynamic> data;
  String? error;

  /// Emri ekziston tashmë: rreshti nuk hyn dhe asgjë nuk ndryshon tek ai.
  bool known = false;
  final notes = <String>[];
}

String _key(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

List<PeopleLine> readPeople(Sheet s, PeopleMap m, String kind, List<J> have) {
  final known = {for (final x in have) _key(x.s('name'))}, taken = {for (final x in have) if (x.has('taxNumber')) x.s('taxNumber')}, numbers = <String, int>{}, seen = <String, int>{}, out = <PeopleLine>[];
  for (var n = m.start; n < s.rows.length; n++) {
    final r = s.rows[n], filled = r.where((c) => cellText(c).isNotEmpty).length;
    Object? cell(String f) => switch (m.at(f)) { null => null, final i => i < r.length ? r[i] : null };
    final name = cellText(cell('name')).trim();
    if (filled == 0 || RegExp(r'^(totali?|gjithsej|shuma|ukupno)\b').hasMatch(plain(r.firstWhere((c) => cellText(c).isNotEmpty)))) continue;
    final d = <String, dynamic>{}, l = PeopleLine(n + 1, d);
    out.add(l);
    for (final f in kPeople[kind]!.keys) {
      if (f == 'debt' || f == 'creditLimit') continue;
      final t = cellText(cell(f)).trim();
      if (t.isEmpty) continue;
      if (t.length > _sizes[f]!) l.notes.add('${kPeople[kind]![f]} u shkurtua');
      d[f] = t.length > _sizes[f]! ? t.substring(0, _sizes[f]!) : t;
    }
    // Excel e fshin zeron e parë të telefonit.
    if (d['phone'] case final String t when RegExp(r'^4[3-9]\d{6}$').hasMatch(t)) d['phone'] = '0$t';
    d['name'] = name.length > 120 ? name.substring(0, 120) : name;
    if (name.isEmpty) l.error = 'Mungon emri';
    if (kind == 'customers') {
      // Me NUI klienti hyn si biznes, prandaj numri duhet të jetë i saktë.
      for (final (f, problem) in [('taxNumber', nuiProblem), ('vatNumber', vatProblem)]) {
        if (d[f] is String) d[f] = (d[f] as String).replaceAll(RegExp(r'\s'), '');
        if (d[f] case final String t) if (problem(t) case final e?) l.error ??= '$e: «$t»';
      }
      if (d['taxNumber'] case final String t) {
        l.known = taken.contains(t);
        if (numbers[t] case final at?) l.error ??= 'NUI përsëritet: është edhe te rreshti $at';
        numbers.putIfAbsent(t, () => n + 1);
      }
    }
    for (final f in ['debt', 'creditLimit']) {
      final t = cellText(cell(f)).trim();
      if (t.isEmpty || t == '-') continue;
      final v = readNumber(cell(f), dot: m.dot);
      if (v == null || v.abs() > 9999999) {
        l.error ??= '${kPeople[kind]![f] ?? f}: «$t» nuk është numër';
      } else if (v < 0) {
        // Disa programe e shkruajnë borxhin me minus; pa e ditur kuptimin nuk hamendësohet.
        l.error ??= '${kPeople[kind]![f]} është nën zero: $t';
      } else {
        d[f] = (v * 100).round() / 100;
      }
    }
    if (l.error != null) continue;
    l.known = l.known || known.contains(_key(name));
    if (seen[_key(name)] case final at?) l.error = 'Emri përsëritet: është edhe te rreshti $at';
    seen.putIfAbsent(_key(name), () => n + 1);
  }
  return out;
}

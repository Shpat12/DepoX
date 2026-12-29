import 'dates.dart';
import 'json.dart';

/// Njohja e asaj që shkruhet te kutia «Kërko ose pyet». Pa AI: vetëm rregulla, në pajisje.
/// Kur pyetja nuk njihet, kutia e thotë; nuk hamendëson.
enum Ask { sales, profit, top, seller, till, shortage, low, expiring, dead, debtors, owed, spent, week }

typedef Question = ({Ask what, Period period, String when});

/// Shembujt që shfaqen te kutia bosh dhe kur pyetja nuk njihet.
const kAskSamples = {
  Ask.sales: 'Sa shita sot?', Ask.profit: 'Sa fitova këtë muaj?', Ask.top: 'Cilat shiten më shumë?', Ask.seller: 'Kush shiti më shumë sot?', Ask.till: 'Sa para ka në arkë?', Ask.shortage: 'A ka mungesa në arkë?',
  Ask.low: 'Çka po mbaron?', Ask.expiring: 'Çka skadon?', Ask.dead: 'Çka nuk shitet?', Ask.debtors: 'Kush më ka borxh?', Ask.owed: 'Sa u kam borxh distributorëve?', Ask.spent: 'Sa shpenzova këtë muaj?', Ask.week: 'Sa duhet të paguaj këtë javë?',
};

final _letter = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// Pa shenja dhe pa «ë», «ç»; «q» dhe «ç» njësoj, sepse shpesh shkruhet «qka» për «çka».
String fold(String s) {
  const map = {'ë': 'e', 'ç': 'c', 'q': 'c', 'á': 'a', 'à': 'a', 'é': 'e', 'è': 'e', 'ö': 'o', 'ü': 'u', 'š': 's', 'ž': 'z', 'č': 'c', 'ć': 'c'};
  final b = StringBuffer();
  for (final r in s.toLowerCase().runes) {
    final c = String.fromCharCode(r), x = map[c] ?? c;
    b.write(_letter.hasMatch(x) ? x : ' ');
  }
  return b.toString().replaceAll(RegExp(r' +'), ' ').trim();
}

/// Si dëgjohet: «koka kola» dhe «Coca-Cola» janë njësoj.
String _sound(String folded) {
  final t = folded.replaceAll('x', 'ks').replaceAll('c', 'k').replaceAll('y', 'i').replaceAll('w', 'v').replaceAll(' ', '');
  final b = StringBuffer();
  for (var i = 0; i < t.length; i++) {
    if (i == 0 || t[i] != t[i - 1] || t.codeUnitAt(i) < 58) b.write(t[i]);
  }
  return b.toString();
}

/// Sa shkronja ndryshojnë, deri në [most]; përtej saj kthehet most + 1.
int distance(String a, String b, int most) {
  if ((a.length - b.length).abs() > most) return most + 1;
  var prev = List.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final now = List.filled(b.length + 1, i);
    for (var j = 1; j <= b.length; j++) {
      final swap = prev[j - 1] + (a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1), gap = (prev[j] < now[j - 1] ? prev[j] : now[j - 1]) + 1;
      now[j] = swap < gap ? swap : gap;
    }
    prev = now;
  }
  return prev[b.length];
}

/// Fjala është [stem] ose fillon me të; fjalëve të gjata u falet një shkronjë.
bool _is(String word, String stem) => word.startsWith(stem) || stem.length >= 5 && word.length >= stem.length - 1 && distance(word.length > stem.length ? word.substring(0, stem.length) : word, stem, 1) <= 1;

const _asking = {'sa', 'kush', 'kujt', 'cka', 'cfare', 'cila', 'cilat', 'cili', 'cilet', 'kur', 'ku', 'pse', 'si', 'a', 'trego', 'tregom'};

/// Duket si pyetje, edhe kur nuk njihet.
bool looksAsked(String input) {
  final w = fold(input).split(' ');
  return input.trim().endsWith('?') || w.length > 1 && _asking.contains(w.first);
}

({Period period, String when})? _when(List<String> w) {
  bool has(String s) => w.any((x) => x.startsWith(s));
  final past = has('kalua') || has('shkuar') || has('fundit') && has('muaj');
  final now = DateTime.now(), monday = 1 - now.weekday;
  String month(int by, [int day = 1]) => isoDate(DateTime(now.year, now.month + by, day));
  if (has('pardje')) return (period: (from: today(-2), to: today(-2)), when: 'pardje');
  if (has('dje')) return (period: (from: today(-1), to: today(-1)), when: 'dje');
  if (w.contains('sot') || has('sotm') || has('sotsh')) return (period: (from: today(), to: today()), when: 'sot');
  if (has('jav')) return past ? (period: (from: today(monday - 7), to: today(monday - 1)), when: 'javën e kaluar') : (period: (from: today(monday), to: today()), when: 'këtë javë');
  if (has('muaj') || has('muj')) return past ? (period: (from: month(-1), to: month(0, 0)), when: 'muajin e kaluar') : (period: (from: month(0), to: today()), when: 'këtë muaj');
  if (w.any((x) => x.startsWith('vit') && !x.startsWith('vita'))) return past ? (period: (from: '${now.year - 1}-01-01', to: '${now.year - 1}-12-31'), when: 'vitin e kaluar') : (period: (from: '${now.year}-01-01', to: today()), when: 'këtë vit');
  return null;
}

/// Pyetjet e njohura te ky tekst; bosh kur nuk është pyetje që dihet. Më shumë se një vetëm kur fjala vlen për të dyja («borxhet»).
List<Question> questions(String input) {
  final w = fold(input).split(' ').where((x) => x.isNotEmpty).toList();
  if (w.isEmpty) return const [];
  bool has(String s) => w.any((x) => _is(x, s));
  bool any(List<String> l) => l.any(has);
  bool word(List<String> l) => l.any(w.contains);
  final at = _when(w), t = (from: today(), to: today());
  final month = (period: (from: '${today().substring(0, 8)}01', to: today()), when: 'këtë muaj'), week = (period: (from: today(-6), to: today()), when: '7 ditët e fundit');
  Question q(Ask what, [({Period period, String when})? other]) => (what: what, period: (at ?? other)?.period ?? t, when: (at ?? other)?.when ?? 'sot');

  final sold = w.any((x) => x.startsWith('shit') || x == 'shet' || x == 'shesim' || x == 'shes' || x == 'shesin') || has('shitje') || has('xhiro'), not = word(['nuk', 'pa', 's', 'su', 'ska', 'asnjehere']);
  final cash = word(['para', 'parat', 'parate', 'cash', 'kesh', 'lek', 'euro']), till = w.any((x) => const {'arke', 'arka', 'arkes', 'arken', 'arkat', 'sirtar', 'sirtari', 'kase', 'kasa'}.contains(x));

  if (w.any((x) => x.startsWith('pagu') || x.startsWith('pages')) && (w.contains('duhet') || w.contains('kam') || w.contains('kemi') || w.any((x) => x.startsWith('jav')))) return [q(Ask.week)];
  if (has('borxh') || has('detyro') || word(['hua', 'veresi', 'veresie'])) {
    final mine = word(['kam', 'kemi', 'u', 'kujt', 'jam', 'jemi', 'detyrohem', 'detyrohemi']) || any(['distribut', 'furnit', 'firma', 'firmes', 'firmave', 'furniz']), theirs = word(['kane', 'ka', 'kush', 'na', 'me', 'mi', 'detyrohen', 'detyrohet']) || has('klient');
    return [if (theirs && !mine || mine == theirs) q(Ask.debtors), if (mine && !theirs || mine == theirs) q(Ask.owed)];
  }
  if (any(['mungo', 'munges', 'diferenc'])) return [q(Ask.shortage)];
  if (has('skad') || word(['afat', 'afati', 'afatin', 'afatet'])) return [q(Ask.expiring)];
  if (has('leviz') && not || sold && not && !word(['sa'])) return [q(Ask.dead)];
  if (any(['shpenz', 'harxh'])) return [q(Ask.spent, month)];
  if (!word(['kush']) && any(['fitim', 'fitov', 'fitoj', 'fitua', 'fituem', 'fitoi'])) return [q(Ask.profit)];
  if (any(['mbaro', 'mbaru', 'perfundim', 'perfundoj']) || any(['porosis', 'porosit']) && word(['cka', 'cfare', 'duhet', 'sa']) || w.join(' ').contains(RegExp(r'pa stok|stok i ulet|pak stok|afer fund'))) return [q(Ask.low)];
  if (sold) {
    if (word(['kush', 'cili', 'cilet']) || any(['punet', 'puntor', 'arketar']) || w.any((x) => x.startsWith('shites'))) return [q(Ask.seller)];
    if (word(['cilat', 'cila', 'cka', 'cfare', 'top', 'produkt', 'produkte', 'produktet', 'malli', 'mall']) || w.any((x) => x.startsWith('shitura')) || word(['me']) && any(['shum', 'mir'])) return [q(Ask.top, week)];
    // «Shitjet» vetëm është faqja; me kohë ose me «sa» është pyetje.
    if (w.length > 1 || at != null) return [q(Ask.sales)];
    return w.first.startsWith('shitje') ? const [] : [q(Ask.sales)];
  }
  // «dje sa», «sa sot»
  if (at != null && word(['sa']) && w.length <= 4 && !cash && !till) return [q(Ask.sales)];
  if (cash && (till || word(['sa', 'ka', 'kam', 'kemi'])) || till && word(['sa'])) return [q(Ask.till)];
  return const [];
}

/* ── Kërkimi me emër ── */

/// Fjalët që rrethojnë emrin te «sa kushton coca» ose «çmimi i kolës».
const _around = {'sa', 'kushton', 'kushtojne', 'cmimi', 'cmim', 'cmimin', 'stoku', 'stok', 'stokun', 'i', 'e', 'te', 'se', 'ka', 'kam', 'kemi', 'ne', 'eshte', 'jane', 'cka', 'cfare', 'a', 'ku', 'trego', 'me', 'copa', 'cope', 'gjeje', 'gjej', 'kerko'};

String nameOf(String input) {
  final w = fold(input).split(' '), rest = [for (final x in w) if (!_around.contains(x)) x];
  return (rest.isEmpty ? w : rest).join(' ');
}

String _root(String w) {
  for (final e in const ['jes', 'ses', 'ja', 'es', 'et', 'at', 'in', 'it', 'en', 'i', 'a', 'e', 'u']) {
    if (w.length - e.length >= 3 && w.endsWith(e)) return w.substring(0, w.length - e.length);
  }
  return w;
}

/// Sa mirë përputhet emri me kërkimin: 0 aspak, më shumë më mirë. [query] ka kaluar te [fold].
int score(String query, String name) {
  if (query.isEmpty) return 0;
  final n = fold(name);
  if (n == query) return 100;
  if (n.startsWith(query)) return 90;
  final words = n.split(' '), parts = query.split(' ');
  if (parts.every((p) => words.any((w) => w.startsWith(p)))) return 80;
  if (parts.every(n.contains)) return 70;
  final a = _sound(query), b = _sound(n);
  if (a.length >= 3 && b.startsWith(a)) return 60;
  if (a.length >= 4 && b.contains(a)) return 50;
  // Çdo fjalë me një ose dy shkronja gabim, sipas gjatësisë.
  bool near(String p) {
    final s = _sound(p), most = s.length >= 7 ? 2 : s.length >= 4 ? 1 : 0;
    return words.any((w) {
      final x = _sound(w);
      return most == 0 ? x.startsWith(s) : distance(s, x, most) <= most || x.length > s.length && distance(s, x.substring(0, s.length), most) <= most;
    });
  }

  // Trajta e shquar: «kafja» është «kafe», «kolës» është «kola».
  if (parts.every((p) => _root(p) != p && words.any((w) => _root(w) == _root(p)))) return 45;
  if (parts.every(near)) return 40;
  if (a.length >= 6 && distance(a, b.length > a.length ? b.substring(0, a.length) : b, 1) <= 1) return 35;
  return 0;
}

/// Rreshtat që përputhen, më të mirët të parët. Kur ka përputhje të sakta, të përafërtat nuk shfaqen.
List<J> search(String query, List<J> rows, {int take = 8, String Function(J)? also}) {
  final hits = [for (final r in rows) if (score(query, r.s('name')) case final s when s > 0 || also != null && query.length >= 3 && also(r).contains(query)) (s == 0 ? 65 : s, r)]
    ..sort((a, b) => a.$1 != b.$1 ? b.$1 - a.$1 : a.$2.s('name').length - b.$2.s('name').length);
  final exact = hits.isNotEmpty && hits.first.$1 >= 65;
  return [for (final (s, r) in hits) if (!exact || s >= 50) r].take(take).toList();
}

/// Numri i shitjes: «#1234» ose vetëm shifra të shkurtra.
int? saleNumber(String input) => switch (RegExp(r'^#?\s*(\d{1,9})$').firstMatch(input.trim())?[1]) { null => null, final n when input.contains('#') || n.length <= 7 => int.parse(n), _ => null };

/// Barkod i plotë, jo një numër i shkurtër.
bool isCode(String input) => RegExp(r'^\d{8,14}$').hasMatch(input.trim());

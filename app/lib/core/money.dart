/// Llogaritje me numra të plotë (cent dhe mijëshe), që arka dhe serveri të japin gjithmonë të njëjtin total.
int cents(double euro) => (euro * 100).round();
int milli(double qty) => (qty * 1000).round();
double euro(int c) => c / 100;
double round3(double v) => (v * 1000).round() / 1000;

/// çmimi × sasia, rrumbullakuar te centi më i afërt (gjysma lart), njësoj si në server
int lineGross(double price, double qty) => ((cents(price) * milli(qty)) / 1000).round();

/// Totali i një rreshti blerjeje, ku çmimi mund të ketë 4 shifra pas presjes.
int costLine(double qty, double cost) => (qty * cost * 100 + 1e-7).round();

/// TVSH-ja brenda një shume me TVSH, në cent, e rrumbullakuar njësoj si në server.
int vatIn(int gross, double rate) => (gross * rate / (100 + rate) + 1e-7).round();

/// Pjesa e një shume që i takon sasisë së kthyer, kur [before] ishte kthyer më herët. Kthimet e pjesshme japin bashkë saktësisht të gjithën.
int partOf(double total, double of, double before, double now) {
  int upTo(double q) => (cents(total) * milli(q) / milli(of) + 1e-9).round();
  return upTo(round3(before + now)) - upTo(before);
}

String _group(String digits) {
  final b = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) b.write('.');
    b.write(digits[i]);
  }
  return b.toString();
}

String _fixed(double v, int decimals) {
  final p = v.abs().toStringAsFixed(decimals).split('.');
  final zero = !p.join().contains(RegExp('[1-9]'));
  return '${v < 0 && !zero ? '-' : ''}${_group(p[0])}${p.length > 1 ? ',${p[1]}' : ''}';
}

String money(double? v) => '${_fixed(v ?? 0, 2)} €';
String qty(double? v) => _fixed(v ?? 0, 3).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r',$'), '');

/// Numër për fushë shkrimi: «1,5»
String numText(double? v) => v == null ? '' : (v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString()).replaceAll('.', ',');

/// Pranon edhe «1,50» edhe «1.50». Kthen null kur s'është numër.
double? parseNum(String? s) {
  var t = (s ?? '').replaceAll(RegExp(r'[€\s]'), '');
  if (t.isEmpty) return null;
  final c = t.lastIndexOf(','), d = t.lastIndexOf('.');
  if (c > -1 && d > -1) {
    t = c > d ? t.replaceAll('.', '').replaceFirst(',', '.') : t.replaceAll(',', '');
  } else {
    t = t.replaceFirst(',', '.');
  }
  return RegExp(r'^-?\d*\.?\d+$|^-?\d+\.$').hasMatch(t) ? double.parse(t) : null;
}

/// Çfarë nuk shkon me një numër të shkruar, ose null. [weight]: pika ndan gjithmonë mijëshet e kilogramit («1.500» = 1,5 kg).
String? numberProblem(String? s, {int dec = 2, double most = 9999999, bool weight = false}) {
  final t = (s ?? '').replaceAll(RegExp(r'[€\s]'), '');
  if (t.isEmpty) return null;
  final v = parseNum(t);
  if (v == null) return 'Nuk është numër';
  if (v < 0) return 'Nuk mund të jetë nën zero';
  // «1.500» mund të jetë njëmijë e pesëqind ose një e gjysmë: në vend që ta hamendësojmë, pyesim.
  if (!weight && RegExp(r'^[1-9]\d{0,2}\.\d{3}$').hasMatch(t)) return 'Shkruani ${t.replaceAll('.', '')} ose ${t.replaceFirst('.', ',')}';
  if (v > most) return t.length > 7 && !t.contains(RegExp('[.,]')) ? 'Shumë i madh. Mos skanuat një barkod?' : 'Më së shumti ${qty(most)}';
  if ((v * _pow10[dec]).roundToDouble() / _pow10[dec] != v) return dec == 0 ? 'Shkruani numër të plotë' : 'Më së shumti $dec shifra pas presjes';
  return null;
}

const _pow10 = [1, 10, 100, 1000, 10000];

extension StrX on String {
  String ifEmpty(String o) => isEmpty ? o : this;
}

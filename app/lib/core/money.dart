/// Llogaritje me numra të plotë (cent dhe mijëshe), që arka dhe serveri të japin gjithmonë të njëjtin total.
int cents(double euro) => (euro * 100).round();
int milli(double qty) => (qty * 1000).round();
double euro(int c) => c / 100;
double round3(double v) => (v * 1000).round() / 1000;

/// çmimi × sasia, rrumbullakuar te centi më i afërt (gjysma lart), njësoj si në server
int lineGross(double price, double qty) => ((cents(price) * milli(qty)) / 1000).round();

/// Totali i një rreshti blerjeje, ku çmimi mund të ketë 4 shifra pas presjes.
int costLine(double qty, double cost) => (qty * cost * 100 + 1e-7).round();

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

extension StrX on String {
  String ifEmpty(String o) => isEmpty ? o : this;
}

bool validEan13(String code) {
  if (!RegExp(r'^\d{13}$').hasMatch(code)) return false;
  var sum = 0;
  for (var i = 0; i < 12; i++) {
    sum += int.parse(code[i]) * (i.isOdd ? 3 : 1);
  }
  return (10 - sum % 10) % 10 == int.parse(code[12]);
}

/// Etiketat e peshores: 2X PPPPP VVVVV C, ku P është kodi i artikullit dhe V pesha në gramë ose çmimi në cent
/// (sipas konfigurimit të peshores).
({String scaleCode, int value})? parseScale(String code) {
  if (!code.startsWith('2') || !validEan13(code)) return null;
  final value = int.parse(code.substring(7, 12));
  return value > 0 ? (scaleCode: '${int.parse(code.substring(2, 7))}', value: value) : null;
}

/// «3*5449000000439» = tri copë
({double qty, String code}) parseScan(String input) {
  final t = input.trim();
  final m = RegExp(r'^(\d+(?:[.,]\d+)?)\s*[*xX]\s*(.+)$').firstMatch(t);
  return m == null ? (qty: 1, code: t) : (qty: double.parse(m[1]!.replaceFirst(',', '.')), code: m[2]!.trim());
}

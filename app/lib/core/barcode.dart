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

/// Kamera e lexon të njëjtin kod disa herë në sekondë. Kodi pranohet një herë, dhe përsëri vetëm
/// pasi të jetë larguar nga kamera: përndryshe një artikull i mbajtur para saj do të shtohej pa ndalur.
class ScanGate {
  static const away = Duration(milliseconds: 1500);
  final _seen = <String, DateTime>{};
  bool take(String code, DateTime now) {
    final before = _seen[code];
    _seen[code] = now;
    return before == null || now.difference(before) >= away;
  }
}

/// I njëjti barkod lexohet me 12 shifra (UPC) ose me 13, me zero në fillim, sipas pajisjes.
String? twinCode(String code) => switch (code) {
      _ when RegExp(r'^\d{12}$').hasMatch(code) => '0$code',
      _ when RegExp(r'^0\d{12}$').hasMatch(code) => code.substring(1),
      _ => null,
    };

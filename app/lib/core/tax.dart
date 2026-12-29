/// Numrat e ATK-së, me të njëjtat rregulla si serveri (core/TaxNumber.java). Null kur janë në rregull.
String? nuiProblem(String s) => RegExp(r'^(81\d{7}|6\d{8}|[12]\d{9})$').hasMatch(s.replaceAll(RegExp(r'\s'), '')) ? null : 'NUI ka 9 shifra dhe fillon me 81 ose 6';
String? vatProblem(String s) => RegExp(r'^3\d{8}$').hasMatch(s.replaceAll(RegExp(r'\s'), '')) ? null : 'Numri i TVSH-së ka 9 shifra dhe fillon me 3';

/// Mbi këtë shumë bizneset paguajnë mes vete vetëm me bankë ose kartelë (ligji 08/L-257, neni 6.9).
const kCashLimit = 300.0;
const kCashRule = 'Mbi 300 € bizneset paguajnë vetëm me bankë ose kartelë (ligji 08/L-257, neni 6.9).';

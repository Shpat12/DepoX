import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/fiscal.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/local.dart';
import 'package:marketetos/core/print.dart';
import 'package:pdf/pdf.dart';

/// Kuponët shembull për dokumentet e ATK-së: OUT=dosja flutter test test/kuponet_test.dart. Pa OUT nuk bën asgjë.
void main() => test('letra', () async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final db = await Local.open(':memory:'), f = Fiscal(db), p = PrintService(db), mark = File('assets/sef/rks.png').readAsBytesSync();
  f.save('r', mode: 'live', key: FiscalKey.create(), nui: 810000000, branch: 5130484, pos: 1, app: 9, city: 'Prishtinë', serial: 1, at: DateTime(2026, 12, 28));
  final shop = J({'name': 'Market Demo', 'legalName': 'Market Demo SH.P.K.', 'taxNumber': '810000000', 'vatNumber': '330000000', 'vatRegistered': true, 'receiptFooter': 'Faleminderit!'}), place = J({'name': 'Njësia 1', 'address': 'Rr. Shembull 1', 'city': 'Prishtinë', 'phone': '+383 44 000 000'});
  J i(String n, double q, double c, double t, double v, [double d = 0]) => J({'name': n, 'unit': 'copë', 'qty': q, 'unitPrice': c, 'discount': d, 'total': t, 'vatRate': v});
  final goods = [i('Qumësht 1L', 2, 1.19, 2.14, 8, .24), i('Bukë e bardhë', 1, .6, .6, 8), i('Coca-Cola 1.5L', 3, 1.5, 4.5, 18)], pay = [{'method': 'cash', 'amount': 7.24}];
  Map<String, dynamic> c(int type, List<J> l, DateTime at, [int ref = 0]) => {...f.issue('r', type, items: l, payments: J.list(pay), operator: '03 Arta', registered: true, at: at, reference: ref)};
  final a = c(kSale, goods, DateTime(2026, 12, 28, 13, 28));
  J sale([Map<String, dynamic> m = const {}]) => J({'userName': 'Arta K.', 'staffNo': 3, 'total': 7.24, 'payments': pay, 'items': [for (final g in goods) g.m], 'coupons': [a], ...m});
  final back = c(kReturn, [goods[1]], DateTime(2026, 12, 28, 15, 2), a['no'] as int), off = c(kSale, goods, DateTime(2026, 12, 28, 15, 40)), can = c(kCancel, goods, DateTime(2026, 12, 28, 15, 44), off['no'] as int);
  final out = {
    '1': couponLines(sale(), J(a), shop, place, mark: mark),
    '2': couponLines(sale(), J(back), shop, place, mark: mark, back: J({'items': [{...goods[1].m}], 'total': .6, 'earlier': 0, 'reason': 'e prishur', 'userName': 'Arta K.', 'staffNo': 3})),
    '3': couponLines(sale({'coupons': [off], 'voidReason': 'gabim në pagesë', 'voidedByName': 'Pronari Demo', 'voidedByNo': 1}), J(can), shop, place, mark: mark),
    '4': couponLines(sale(), J({...off, 'offline': true}), shop, place, mark: mark),
    '5': couponLines(sale(), J(a), shop, place, mark: mark, copy: true),
  };
  for (final e in out.entries) {
    File('${Platform.environment['OUT']}/${e.key}.pdf').writeAsBytesSync(await p.linesPdf(e.value, const PdfPageFormat(80 * PdfPageFormat.mm, 300 * PdfPageFormat.mm, marginLeft: 4 * PdfPageFormat.mm, marginRight: 4 * PdfPageFormat.mm)));
  }
}, skip: Platform.environment['OUT'] == null);

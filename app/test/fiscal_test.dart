import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/api.dart';
import 'package:marketetos/core/fiscal.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/local.dart';
import 'package:marketetos/core/money.dart';
import 'package:marketetos/core/print.dart';

/// Shembulli i ATK-së ka totale të shkruara me dorë, që nuk dalin nga grupet.
class _Sample extends Coupon {
  const _Sample({required super.verification})
      : super(
          nui: 601138177, no: 1234, branch: 1, city: 'Prishtine', operator: 'Kushtrimi', pos: 1, app: 123456, type: kSale, time: 1708187548,
          items: const [
            (name: 'uje rugove', price: 150, unit: 'cope', qty: 3, total: 450, rate: 'C', type: 'TT'), (name: 'sendviq', price: 300, unit: 'cope', qty: 2, total: 600, rate: 'E', type: 'TT'),
            (name: 'buke', price: 80, unit: 'cope', qty: 4, total: 320, rate: 'D', type: 'TT'), (name: 'machiato e madhe', price: 150, unit: 'cope', qty: 3, total: 450, rate: 'E', type: 'TT'),
          ],
          payments: const [(1, 500), (2, 1000), (3, 320)],
          groups: const [(rate: 'C', net: 450, tax: 0), (rate: 'D', net: 320, tax: 26), (rate: 'E', net: 1050, tax: 189)],
        );
  @override
  int get total => 1820;
  @override
  int get net => 1605;
}

void main() {
  // Shembulli nga dokumentimi publik i ATK-së (github.com/fiskalizimi/pos-csharp).
  test('protobuf: i njëjtë bajt për bajt me shembullin e ATK-së', () {
    const want = 'CIHI0p4CENIJGAEiCVByaXNodGluZSoJS3VzaHRyaW1pMAE4wMQHQhAxMjM0NTY3ODkwMTIzNDU2SAFQnL/DrgZaJAoKdWplIHJ1Z292ZRCWARoEY29wZSUAAEBAKMIDMgFDOgJUVFohCgdzZW5kdmlxEKwCGgRjb3BlJQAAAEAo2AQyAUU6AlRUWh0KBGJ1a2UQUBoEY29wZSUAAIBAKMACMgFEOgJUVFoqChBtYWNoaWF0byBlIG1hZGhlEJYBGgRjb3BlJQAAQEAowgMyAUU6AlRUYgUIARD0A2IFCAIQ6AdiBQgDEMACaJwOcgYKAUMQwgNyCAoBRBDAAhgacgkKAUUQmggYvQF41wGAAcUM';
    expect(base64Encode(const _Sample(verification: '1234567890123456').pos_()), want);
  });

  test('pjesa e qytetarit: e njëjtë me shembullin', () => expect(base64Encode(const _Sample(verification: '').citizen()), startsWith('CIHI0p4CENIJGAEgATABOJy/w64GQJwOSgYKAUMQwgNKCAoBRBDAAhgaSgkKAUUQmggYvQFQ1w')));

  test('OpenSSL e pranon nënshkrimin dhe kërkesën për certifikatë', () async {
    if (!Platform.isLinux) return;
    final d = await Directory.systemTemp.createTemp('fiskal');
    String f(String n) => '${d.path}/$n';
    for (var i = 0; i < 12; i++) {
      final k = FiscalKey.create();
      expect(FiscalKey.of(k.secret).public, k.public);
      File(f('p')).writeAsStringSync(k.public);
      File(f('d')).writeAsStringSync('kupon $i');
      File(f('s')).writeAsBytesSync(base64Decode(k.sign('kupon $i')));
      final v = await Process.run('openssl', ['dgst', '-sha256', '-verify', f('p'), '-signature', f('s'), f('d')]);
      expect('${v.stdout}', contains('Verified OK'));
      File(f('c')).writeAsStringSync(k.csr(business: 'Marketi Çlirimi', nui: 600122369, branch: 2, pos: 7));
      final c = await Process.run('openssl', ['req', '-in', f('c'), '-noout', '-verify', '-subject', '-nameopt', 'utf8']);
      expect('${c.stdout}${c.stderr}', allOf(contains(' OK'), contains('600122369'), contains('Marketi Çlirimi')));
    }
    await d.delete(recursive: true);
  });

  group('arka', () {
    late Local db;
    late Fiscal f;
    final biz = J({'fiscalMode': 'test'});
    J item(double q, double price, double rate, {double discount = 0}) => J({'name': 'X', 'unit': 'copë', 'qty': q, 'unitPrice': price, 'discount': discount, 'total': euro(lineGross(price, q)) - discount, 'vatRate': rate});
    Map<String, dynamic> issue(int type, List<J> items, {int reference = 0, bool registered = true}) => f.issue('r', type, items: items, payments: [J({'method': 'cash', 'amount': 1.0})], operator: 'Arta', registered: registered, at: DateTime.utc(2026), reference: reference);
    setUp(() async {
      db = await Local.open(':memory:');
      f = Fiscal(db);
      f.save('r', mode: 'test', key: FiscalKey.create(), nui: 1, branch: 3, pos: 12, app: 9, city: 'Pejë', seq: 40);
    });

    test('numrat janë të vetëm për çdo arkë dhe nuk kthehen mbrapa', () {
      expect(issue(kSale, [item(1, 1, 18)])['no'], 410312);
      expect(issue(kSale, [item(1, 1, 18)])['no'], 420312);
      f.save('r', mode: 'test', key: FiscalKey.create(), nui: 1, branch: 3, pos: 12, app: 9, city: 'Pejë', seq: 5);
      expect(issue(kSale, [item(1, 1, 18)])['no'], 430312);
    });

    test('TVSH-ja rrumbullakohet për gjithë normën; pa TVSH shkronja është A', () {
      // Tri rreshta nga 0,05 €: secili veç e veç do të jepte 0,01 × 3 = 0,03, bashkë 0,15 × 18/118 = 0,02.
      final c = issue(kSale, [item(1, .05, 18), item(1, .05, 18), item(1, .05, 18)]);
      expect([c['total'], c['vat']], [.15, .02]);
      expect(issue(kSale, [item(1, 1, 18)], registered: false)['vat'], 0);
      expect(() => issue(kSale, [item(1, 1, 10)]), throwsA(isA<Fail>()));
      expect(() => issue(kReturn, [item(1, 1, 18)]), throwsA(isA<Fail>()));
      expect([rateLetter(0, registered: true), rateLetter(8, registered: true), rateLetter(18, registered: true)], ['C', 'D', 'E']);
    });

    test('gjendja: e fikur, e paregjistruar, gati, e zënë nga një pajisje tjetër', () {
      expect(f.state(J({}), 'r'), FiscalState.off);
      expect(f.state(J({'fiscalMode': 'live'}), 'r'), FiscalState.missing);
      expect(f.state(biz, 'r'), FiscalState.ready);
      expect(f.state(biz, 'r', serverKey: 'tjetër'), FiscalState.missing);
    });

    test('kuponi i shtypur: QR dhe shënimi i provës', () {
      final c = issue(kSale, [item(2, 1.1, 8)]);
      J sale(String mode) => J({'number': 1, 'soldAt': '2026-01-01T10:00:00Z', 'cashier': 'Arta', 'total': 2.2, 'payments': <Object>[], 'items': [item(2, 1.1, 8).m], 'fiscal': {...c, 'mode': mode}});
      String text(String mode) => String.fromCharCodes(escPos(receiptLines(sale(mode), J({'name': 'M', 'vatRegistered': true}), null)));
      expect(text('test'), allOf(contains('410312'), contains('\x1D(k'), contains('${c['qr']}'), contains('PROV'), contains('nuk ')));
      expect(text('live'), allOf(contains('KUPON FISKAL'), isNot(contains('PROV'))));
    });
  });

  test('kthimet me pjesë japin bashkë saktësisht shumën e shitjes', () {
    for (final (total, of) in [(10.0, 3.0), (.05, 7.0), (6.99, 1.333), (.01, 2.0)]) {
      var sum = 0, before = 0.0;
      while (before < of) {
        final now = round3(of - before < .4 ? of - before : .4);
        final part = partOf(total, of, before, now);
        expect(part, greaterThanOrEqualTo(0));
        sum += part;
        before = round3(before + now);
      }
      expect(sum, cents(total));
    }
  });
}

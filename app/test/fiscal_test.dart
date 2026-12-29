import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/api.dart';
import 'package:marketetos/core/fiscal.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/local.dart';
import 'package:marketetos/core/logo.dart';
import 'package:marketetos/core/money.dart';
import 'package:marketetos/core/print.dart';
import 'package:marketetos/pages/fiscal.dart';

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
    J item(double q, double price, double rate, {double discount = 0, String name = 'X', String unit = 'copë'}) => J({'name': name, 'unit': unit, 'qty': q, 'unitPrice': price, 'discount': discount, 'total': euro(lineGross(price, q)) - discount, 'vatRate': rate});
    Map<String, dynamic> issue(int type, List<J> items, {int reference = 0, bool registered = true, DateTime? at}) => f.issue('r', type, items: items, payments: [J({'method': 'cash', 'amount': 1.0})], operator: '03 Arta', registered: registered, at: at ?? DateTime(2026, 1, 1, 10), reference: reference);
    void save({int serial = 3, int today = 0}) => f.save('r', mode: 'test', key: FiscalKey.create(), nui: 1, branch: 5130484, pos: 12, app: 9, city: 'Pejë', serial: serial, today: today, at: DateTime(2026));
    setUp(() async {
      db = await Local.open(':memory:');
      f = Fiscal(db);
      save(today: 4);
    });

    test('numrat: regjistrimi dhe radha, dhe numri ditor që nis nga 1 çdo ditë', () {
      final a = issue(kSale, [item(1, 1, 18)]), b = issue(kSale, [item(1, 1, 18)]);
      expect([a['no'], b['no']], [3000000001, 3000000002]);
      expect([a['dayNo'], b['dayNo'], a['branch'], a['pos']], [5, 6, 5130484, 12]); // katër i kishte lëshuar sot një pajisje tjetër
      expect(issue(kSale, [item(1, 1, 18)], at: DateTime(2026, 1, 2, 0, 1))['dayNo'], 1);
      save(serial: 4); // regjistrim i ri: asnjë numër nuk përsëritet
      expect(issue(kSale, [item(1, 1, 18)])['no'], 4000000001);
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

    test('i njëjti artikull bëhet një rresht, me peshën dhe shumën e mbledhur', () {
      final g = Fiscal.grouped([item(.512, 6.99, 8, name: 'Djathë', unit: 'kg'), item(1, 1, 18, name: 'Ujë'), item(.3, 6.99, 8, name: 'Djathë', unit: 'kg')]);
      expect(g.length, 2);
      expect([g[0].n('qty'), g[0].n('total')], [.812, euro(lineGross(6.99, .512) + lineGross(6.99, .3))]);
      expect(Fiscal.grouped([item(1, 1, 18), item(1, 1.2, 18)]).length, 2); // çmimet e ndryshme të një shitjeje të vjetër nuk përzihen
    });

    test('njësitë dhe kategoritë sipas listës së ATK-së', () {
      expect([for (final u in ['copë', 'kg', 'l', 'pako', 'm', 'arkë', 'thes']) unitCode(u)], ['CP', 'KGN', 'LTR', 'PK', 'LM', 'XBX', 'thes']);
      expect([for (final c in ['Pije', 'Pije joalkoolike', 'Pije alkoolike', 'Birra', 'Verë', 'Veror', 'Mish', 'Bukë dhe furrë', 'Bulmet', 'Pemë e perime', 'Duhan', 'Higjienë', 'Veshje', 'Lodra', null]) kindCode(null, c)],
          ['PJA', 'PJA', 'PAL', 'PAL', 'PAL', 'TT', 'MPM', 'PM', 'AU', 'PP', 'DUH', 'KO', 'VM', 'TT', 'TT']);
      expect(kindCode('AU', 'Pije'), 'AU');
      expect(kKinds.keys.every((k) => RegExp(r'^[A-Z]{2,3}$').hasMatch(k)), true);
    });

    test('gjendja: e fikur, e paregjistruar, gati, e zënë nga një pajisje tjetër', () {
      final mine = f.device('r')!.s('public');
      expect(f.state(J({}), 'r'), FiscalState.off);
      expect(f.state(J({'fiscalMode': 'live'}), 'r'), FiscalState.missing);
      expect(f.state(biz, 'r'), FiscalState.ready);
      expect(f.state(biz, 'r', reg: J({'fiscalKey': mine})), FiscalState.ready);
      expect(f.state(biz, 'r', reg: J({'fiscalKey': 'tjetër'})), FiscalState.missing);
      expect(f.state(biz, 'r', reg: J({'fiscalKey': null})), FiscalState.missing); // numri i njësisë ndryshoi
      db.setJson('fiscal:r', {...f.device('r')!.m}..remove('serial'));
      expect(f.state(biz, 'r'), FiscalState.missing); // e regjistruar nga versioni 1.6.0
    });

    /* ── Kuponi në letër ── */
    final shop = J({'name': 'Market Demo', 'legalName': 'Market Demo SH.P.K.', 'taxNumber': '810000000', 'vatNumber': '330000000', 'vatRegistered': true, 'receiptFooter': 'Faleminderit!'}), place = J({'name': 'Njësia 1', 'address': 'Rr. Shembull 1', 'city': 'Prishtinë', 'phone': '+383 44 000 000'});
    final goods = [item(2, 1.19, 8, name: 'Qumësht 1L', discount: .24), item(1, .6, 8, name: 'Bukë e bardhë'), item(3, 1.5, 18, name: 'Coca-Cola 1.5L me shumë fjalë në emrin e saj të gjatë')];
    J sale(Map<String, dynamic> c, [Map<String, dynamic> more = const {}]) => J({'soldAt': '2026-01-01T10:00:00', 'userName': 'Arta K.', 'staffNo': 3, 'total': 7.24, 'payments': [{'method': 'card', 'amount': 7.24}], 'items': [for (final g in goods) g.m], 'coupons': [c], ...more});
    List<String> paper(List<PLine> lines, int cols) {
      // Hiqen komandat dhe QR-ja: mbeten rreshtat siç i sheh klienti.
      final raw = escPos([for (final l in lines) if (l.kind != PKind.qr && l.kind != PKind.mark) l], cols: cols), out = <String>[], b = StringBuffer();
      for (var i = 0; i < raw.length; i++) {
        final x = raw[i];
        if (x == 0x1B || x == 0x1D) {
          i += raw[i + 1] == 0x40 ? 1 : raw[i + 1] == 0x56 ? 3 : 2;
        } else if (x == 10) {
          out.add('$b');
          b.clear();
        } else {
          b.writeCharCode(const {0x89: 0xEB, 0xD3: 0xCB, 0x87: 0xE7, 0x80: 0xC7, 0xD5: 0x20AC}[x] ?? x);
        }
      }
      return out;
    }

    test('kuponi i rregullt ka çdo të dhënë që kërkon neni 25.18', () {
      final c = J({...issue(kSale, goods), 'mode': 'live'});
      for (final cols in [48, 32]) {
        final t = paper(couponLines(sale(c.m), c, shop, place), cols), all = t.map((l) => l.trim()).join(' '); // në letrën e ngushtë rreshtat thyhen
        for (final x in ['TATIMPAGUESI: MARKET DEMO SH.P.K.', 'EMRI I NJËSISË: NJËSIA 1', 'ADRESA E NJËSISË: RR. SHEMBULL 1', 'VENDI: PRISHTINË', 'NF-NUI: 810000000', 'NUMRI I TVSH-SË: 330000000', 'ARTA K. (Nr. 03)', 'KUPON FISKAL', 'QUMËSHT 1L', '2 X 1.19', '2.38 D', 'Ulje 10%', '-0.24', '4.50 E', '7.24', 'POS', 'TVSH D 8%', 'TVSH E 18%', 'TOTALI PA TVSH', 'ARTIKUJ - 3', '3000000001', '01/01/2026 10:00', '5130484-810000000-12', 'NUIKF: ${c.s('verificationNo')}', 'KUPON FISKAL DITOR NR. 0005', 'e-kupon']) {
          expect(all, contains(x), reason: '$cols: $x');
        }
        expect(all, isNot(contains('PROV')));
        expect(all, isNot(contains('OFFLINE')));
        expect(all, isNot(contains('KOPJE')));
        for (final l in t) {
          expect(l.length, lessThanOrEqualTo(cols), reason: l);
        }
        // 2.14 + 0.60 = 2.74 me 8%, 4.50 me 18%.
        expect(t.firstWhere((l) => l.startsWith('TVSH D')), endsWith('0.20€'));
        expect(t.firstWhere((l) => l.startsWith('TVSH E')), endsWith('0.69€'));
        expect(t.firstWhere((l) => l.startsWith('TOTALI PA')), endsWith('6.35€'));
      }
      expect(couponLines(sale(c.m), c, shop, place).where((l) => l.kind == PKind.qr).single.left, c.s('qr'));
    });

    test('prova, «OFFLINE», kopja, kthimi dhe anulimi dallohen', () {
      final c = issue(kSale, goods);
      String text(J s, J c, {bool copy = false, J? back}) => paper(couponLines(s, c, shop, place, copy: copy, back: back), 48).join('\n');
      expect(text(sale(c), J(c)), allOf(contains('PROV'), contains('nuk është kupon fiskal')));
      expect(text(sale(c), J({...c, 'mode': 'live', 'offline': true})), contains('OFFLINE'));
      expect(text(sale(c), J({...c, 'mode': 'live'}), copy: true), startsWith('KOPJE E KUPONIT'));
      final back = J({'items': [{...goods[1].m, 'total': .6}], 'total': .6, 'earlier': 1.07, 'userName': 'Blerim', 'staffNo': 4, 'reason': 'e prishur'});
      final r = text(sale(c), J({...issue(kReturn, [goods[1]], reference: c['no'] as int), 'mode': 'live'}), back: back);
      expect(r, allOf([contains('KUPON FISKAL KTHIMI'), contains('KUPON FISKAL NR. 3000000001'), contains('DATË: 01/01/2026 10:00'), contains('KTHIMI I ARTIKUJVE'), contains('-0.60 D'), contains('BLERIM (Nr. 04)'), contains('ARTIKUJ TË KTHYER - 1')]));
      expect(r.split('\n').firstWhere((l) => l.contains('MBETUR')), endsWith('5.57€')); // 7.24 - 0.60 - 1.07
      final v = text(sale(c, {'voidReason': 'gabim në pagesë', 'voidedByName': 'Shefi', 'voidedByNo': 1}), J({...issue(kCancel, goods, reference: c['no'] as int), 'mode': 'live'}));
      expect(v, allOf(contains('KUPON FISKAL I ANULUAR'), contains('ARSYEJA E ANULIMIT: GABIM NË PAGESË'), contains('SHEFI (Nr. 01)')));
    });

    test('shenja «RKS MF» del në letër brenda masave të ATK-së: 15 × 8 deri 20 × 10 mm', () {
      final r = logoRaster(File('assets/sef/rks.png').readAsBytesSync(), 384), w = r[4] + 256 * r[5], h = r[6] + 256 * r[7];
      expect(w, inInclusiveRange(15, 20)); // bajti është 8 pika, pra 1 mm
      expect(h / 8, inInclusiveRange(8, 10));
    });

    test('pa TVSH: shkronja A dhe asnjë rresht TVSH-je', () {
      final c = J({...issue(kSale, goods, registered: false), 'mode': 'live'}), t = paper(couponLines(sale(c.m), c, J({...shop.m, 'vatRegistered': false}), place), 48).join('\n');
      expect(t, allOf(contains('2.38 A'), isNot(contains('TVSH D')), isNot(contains('NUMRI I TVSH'))));
    });

    test('fatura e zakonshme nuk përmend kuponin fiskal si të vlefshëm', () {
      final t = paper(receiptLines(J({'number': 1, 'soldAt': '2026-01-01T10:00:00Z', 'cashier': 'Arta', 'total': 2.2, 'payments': <Object>[], 'items': [item(2, 1.1, 8).m]}), J({'name': 'M', 'vatRegistered': true}), null), 48).join('\n');
      expect(t, contains('Ky dokument nuk është kupon fiskal'));
    });
  });

  group('eksporti për ATK-në', () {
    test('CSV: ndarësit, thonjëzat dhe formulat nuk e prishin tabelën', () {
      expect([csvCell('a;b'), csvCell('a"b'), csvCell('=1+1'), csvCell('-SUM(A1)'), csvCell('-1,50'), csvCell('@x'), csvCell('ë')], ['"a;b"', '"a""b"', "'=1+1", "'-SUM(A1)", '-1,50', "'@x", 'ë']);
    });

    test('çdo rresht ka po aq kolona sa koka, dhe PDF-ja hapet', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final row = J({'issuedAt': '2026-01-01T10:00:00Z', 'type': 1, 'status': 'pending', 'total': 1.2, 'vat': .2, 'offline': true, 'details': 'x' * 900, 'signature': 'y'});
      for (final part in ['coupons', 'waiting', 'log']) {
        final t = exportTable(part, [row, row]);
        expect(t.rows.every((r) => r.length == t.head.length), true, reason: part);
        expect(exportCsv(['A'], t.head, t.rows).split('\r\n').length, 6);
      }
      final t = exportTable('log', [for (var i = 0; i < 400; i++) J({'at': '2026-01-01T10:00:00Z', 'userName': 'Arta', 'action': 'sale', 'summary': 'Shitja #$i me një përshkrim të gjatë që thyhet në dy rreshta'})]);
      expect(String.fromCharCodes((await exportPdf(['Market'], t.head, t.rows)).take(5)), '%PDF-');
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

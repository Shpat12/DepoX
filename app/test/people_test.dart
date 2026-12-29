import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/message.dart';
import 'package:marketetos/core/people.dart';
import 'package:marketetos/core/table.dart';
import 'package:marketetos/pages/hours.dart';

Sheet csv(String s) => readTables(utf8.encode(s)).first;

void main() {
  test('numrat e telefonit, si shkruhen vërtet', () {
    const ok = {
      '044 123 456': '38344123456', '049/123-456': null, '+383 44 123 456': '38344123456', '00383 45 123 456': '38345123456', '+383 (0) 44 123456': '38344123456', '44123456': '38344123456', '+355 69 123 4567': '355691234567', '+41 79 123 45 67': '41791234567',
      '(044) 123-456': '38344123456', '044 123 456, 049 111 222': '38344123456', '': null, 'nuk ka': null, '123': null, '038 500 600': '38338500600',
    };
    ok.forEach((k, v) => expect(phoneNumber(k), v, reason: k));
  });

  test('klientët nga një tabelë me tituj', () {
    final s = csv('Lista e klientëve;;;\nKlienti;Telefoni;Saldo;Shënim\nAgim Berisha;044 111 222;18,84;\nBesa;49123456;1.250,00;merr mish\n;;5;\nDrita;;-3;\nagim  berisha;;2;\nIlir;;tre;\nGjithsej;;1.274,84;\n');
    final m = guessPeople(s, 'customers');
    expect(m.cols, ['name', 'phone', 'debt', 'note']);
    expect(m.start, 2);
    final l = readPeople(s, m, 'customers', [J({'name': 'BESA'})]);
    expect(l.length, 6);
    expect((l[0].data['debt'], l[0].data['phone'], l[0].known), (18.84, '044 111 222', false));
    expect((l[1].data['debt'], l[1].data['phone'], l[1].known), (1250.0, '049123456', true));
    expect([for (final x in l) x.error], [null, null, 'Mungon emri', 'Borxhi është nën zero: -3', 'Emri përsëritet: është edhe te rreshti 3', 'Borxhi: «tre» nuk është numër']);
  });

  test('distributorët; pa tituj emri është teksti dhe borxhi numri', () {
    final a = csv('Firma,NUI,Nr. i TVSH-së,Tel,Borxhi\nViva,810000001,330000001,038 555 111,1200.50\n'), m = guessPeople(a, 'suppliers');
    expect(m.cols, ['name', 'taxNumber', 'vatNumber', 'phone', 'debt']);
    final x = readPeople(a, m, 'suppliers', const []).single;
    expect((x.data['taxNumber'], x.data['vatNumber'], x.data['debt']), ('810000001', '330000001', 1200.5));
    final b = csv('Agimi,12.50\nBesimi,3\nDrini,7.25\n'), n = guessPeople(b, 'customers');
    expect(n.start, 0);
    expect(n.cols, ['name', 'debt']);
    expect([for (final l in readPeople(b, n, 'customers', const [])) l.data['debt']], [12.5, 3.0, 7.25]);
    final c = csv('Emri;Borxhi\nA;1.250\nB;2.500\n');
    expect(peopleDot(c, guessPeople(c, 'customers')), isNull);
    // Emri shumë i gjatë shkurtohet, skedari bosh nuk rrëzon asgjë.
    expect((readPeople(csv('Emri;Borxhi\n${'x' * 200};1\n'), PeopleMap(1, ['name', 'debt']), 'customers', const []).single.data['name'] as String).length, 120);
  });

  test('orët si tekst', () {
    expect([for (final m in [0, 60, 90, 485]) hoursText(m)], ['0 orë', '1 orë', '1 orë 30 min', '8 orë 5 min']);
    expect(monthName('2027-02-01'), 'Shkurt 2027');
  });
}

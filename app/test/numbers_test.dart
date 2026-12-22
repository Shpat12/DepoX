import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/money.dart';

void main() => test('gabimet e shkrimit te numrat', () {
      for (final ok in ['', '1', '1,5', '1.50', '1500', '12.345,60', '0,05', '€ 3']) {
        expect(numberProblem(ok), isNull, reason: ok);
      }
      for (final (bad, part) in [('abc', 'Nuk është numër'), ('-1', 'nën zero'), ('1.500', '1500 ose 1,500'), ('1,234', '2 shifra'), ('3830001000097', 'barkod'), ('1,2,3', 'Nuk është numër')]) {
        expect(numberProblem(bad), contains(part), reason: bad);
      }
      expect(numberProblem('1.500', weight: true, dec: 3), isNull);
      expect(numberProblem('1,5', dec: 0), contains('të plotë'));
      expect(numberProblem('101', most: 100), contains('Më së shumti 100'));
      expect(numberProblem('1,1255', dec: 4), isNull);
    });

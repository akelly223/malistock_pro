import 'package:flutter_test/flutter_test.dart';
import 'package:malistock_pro/core/utils/montant_en_lettres.dart';

void main() {
  test('nombres en lettres', () {
    const cas = {
      0: 'zéro',
      1: 'un',
      17: 'dix-sept',
      21: 'vingt et un',
      71: 'soixante et onze',
      77: 'soixante-dix-sept',
      80: 'quatre-vingts',
      81: 'quatre-vingt-un',
      91: 'quatre-vingt-onze',
      99: 'quatre-vingt-dix-neuf',
      100: 'cent',
      200: 'deux cents',
      250: 'deux cent cinquante',
      1000: 'mille',
      1980: 'mille neuf cent quatre-vingts',
      80000: 'quatre-vingt mille',
      200000: 'deux cent mille',
      125000: 'cent vingt-cinq mille',
      1000000: 'un million',
      2500750: 'deux millions cinq cent mille sept cent cinquante',
      200000000: 'deux cents millions',
      1000000000: 'un milliard',
    };
    cas.forEach((n, attendu) {
      expect(MontantEnLettres.nombre(n), attendu, reason: '$n');
    });
  });

  test('francs CFA : majuscule, pluriel, arrondi', () {
    expect(MontantEnLettres.francsCfa(125000),
        'Cent vingt-cinq mille francs CFA');
    expect(MontantEnLettres.francsCfa(1), 'Un franc CFA');
    expect(MontantEnLettres.francsCfa(1499.6), 'Mille cinq cents francs CFA');
  });
}

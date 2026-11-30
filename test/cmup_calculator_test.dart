import 'package:flutter_test/flutter_test.dart';
import 'package:malistock_pro/core/utils/cmup_calculator.dart';

void main() {
  group('CmupCalculator.apresEntree', () {
    test('moyenne pondérée entre ancien stock et nouvel achat', () {
      expect(
        CmupCalculator.apresEntree(
            stockAvant: 10, coutAvant: 1000, quantite: 10, prixUnitaire: 1400),
        1200,
      );
    });

    test('stock vide : le nouveau prix devient le coût', () {
      expect(
        CmupCalculator.apresEntree(
            stockAvant: 0, coutAvant: 1000, quantite: 5, prixUnitaire: 1400),
        1400,
      );
    });

    test('stock négatif : le nouveau prix devient le coût', () {
      expect(
        CmupCalculator.apresEntree(
            stockAvant: -3, coutAvant: 1000, quantite: 5, prixUnitaire: 1400),
        1400,
      );
    });

    test('coût inconnu (0) : le nouveau prix devient le coût', () {
      expect(
        CmupCalculator.apresEntree(
            stockAvant: 8, coutAvant: 0, quantite: 2, prixUnitaire: 500),
        500,
      );
    });
  });

  group('CmupCalculator.apresAnnulationEntree', () {
    test('inverse exactement apresEntree', () {
      final apres = CmupCalculator.apresEntree(
          stockAvant: 10, coutAvant: 1000, quantite: 10, prixUnitaire: 1400);
      expect(
        CmupCalculator.apresAnnulationEntree(
            stockAvant: 20, coutAvant: apres, quantite: 10, prixUnitaire: 1400),
        closeTo(1000, 0.0001),
      );
    });

    test('plus de stock restant : coût conservé', () {
      expect(
        CmupCalculator.apresAnnulationEntree(
            stockAvant: 5, coutAvant: 1200, quantite: 5, prixUnitaire: 1400),
        1200,
      );
    });
  });
}

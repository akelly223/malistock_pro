/// Coût moyen unitaire pondéré (CMUP), méthode de valorisation par défaut
/// de Sage Gestion commerciale.
///
/// Exemple : 10 unités en stock à 1 000 F, on en achète 10 à 1 400 F →
/// nouveau coût = (10 × 1 000 + 10 × 1 400) / 20 = 1 200 F.
/// L'ancien stock, acheté moins cher, n'est donc pas réévalué au prix fort,
/// et le coût monte progressivement au fil des achats.
class CmupCalculator {
  const CmupCalculator._();

  /// Coût après une ENTRÉE de [quantite] unités au prix [prixUnitaire].
  ///
  /// Si le stock avant entrée est nul ou négatif (vente sans stock), ou si
  /// l'ancien coût est inconnu (0), le nouveau prix devient le coût.
  static double apresEntree({
    required double stockAvant,
    required double coutAvant,
    required double quantite,
    required double prixUnitaire,
  }) {
    if (quantite <= 0) return coutAvant;
    if (stockAvant <= 0 || coutAvant <= 0) return prixUnitaire;
    return (stockAvant * coutAvant + quantite * prixUnitaire) /
        (stockAvant + quantite);
  }

  /// Coût après ANNULATION d'une entrée (modification d'un achat déjà
  /// reçu) : opération inverse de [apresEntree]. [stockAvant] est le stock
  /// qui INCLUT encore l'entrée annulée.
  ///
  /// Si le stock restant est nul ou si le résultat serait absurde (≤ 0),
  /// on garde le coût actuel, comme le ferait Sage.
  static double apresAnnulationEntree({
    required double stockAvant,
    required double coutAvant,
    required double quantite,
    required double prixUnitaire,
  }) {
    final stockRestant = stockAvant - quantite;
    if (quantite <= 0 || stockRestant <= 0) return coutAvant;
    final cout =
        (stockAvant * coutAvant - quantite * prixUnitaire) / stockRestant;
    return cout > 0 ? cout : coutAvant;
  }
}

/// Représente une ligne saisie par l'utilisateur dans le formulaire
/// d'achat fournisseur, avant calcul et persistance.
///
/// Contrairement à [CartItemInput] (ventes), pas de remise ligne par
/// ligne : un achat fournisseur se négocie globalement, pas article
/// par article (cohérent avec le cahier des charges).
///
/// [quantite] et [prixAchatUnitaire] sont en unités de base (ce qui entre
/// en stock et sert au coût moyen) ; un achat par lot (20 cartons de 50 à
/// 2 800 F) est enregistré 1 000 unités à 56 F, avec [conditionnement] =
/// « Carton » et [facteurConditionnement] = 50 pour le réafficher.
class PurchaseCartItemInput {
  final int articleId;
  final String articleNom;
  final double quantite;
  final double prixAchatUnitaire;
  final String? conditionnement;
  final double facteurConditionnement;

  const PurchaseCartItemInput({
    required this.articleId,
    required this.articleNom,
    required this.quantite,
    required this.prixAchatUnitaire,
    this.conditionnement,
    this.facteurConditionnement = 1,
  });

  double get totalLigne => quantite * prixAchatUnitaire;

  bool get estParLot => conditionnement != null;

  /// Nombre de lots saisis (20 cartons).
  double get quantiteSaisie => quantite / facteurConditionnement;

  /// Prix d'un lot (2 800 F le carton).
  double get prixSaisi => prixAchatUnitaire * facteurConditionnement;

  /// Saisie (nombre de lots, prix d'un lot) convertie en unités de base.
  PurchaseCartItemInput avecSaisie(
          {required double lots, required double prixLot}) =>
      PurchaseCartItemInput(
        articleId: articleId,
        articleNom: articleNom,
        quantite: lots * facteurConditionnement,
        prixAchatUnitaire: prixLot / facteurConditionnement,
        conditionnement: conditionnement,
        facteurConditionnement: facteurConditionnement,
      );

  /// Change de lot en gardant le nombre de lots et le coût d'une unité :
  /// 3 Pièce à 56 → 3 Carton à 2 800.
  PurchaseCartItemInput avecConditionnement(String? libelle, double facteur) {
    final f = libelle == null ? 1.0 : facteur;
    return PurchaseCartItemInput(
      articleId: articleId,
      articleNom: articleNom,
      quantite: quantiteSaisie * f,
      prixAchatUnitaire: prixAchatUnitaire,
      conditionnement: libelle,
      facteurConditionnement: f,
    );
  }

  PurchaseCartItemInput avecQuantite(double quantiteBase) =>
      PurchaseCartItemInput(
        articleId: articleId,
        articleNom: articleNom,
        quantite: quantiteBase,
        prixAchatUnitaire: prixAchatUnitaire,
        conditionnement: conditionnement,
        facteurConditionnement: facteurConditionnement,
      );
}

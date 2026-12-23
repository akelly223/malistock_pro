import 'conditionnement.dart';

/// Entité article (produit). [stockTotal] est la somme du stock sur
/// tous les magasins, [stockMinimum] déclenche l'alerte de stock faible.
class ArticleEntity {
  final int id;
  final String code;
  final String nom;
  final int? categorieId;
  final String? categorieNom;

  /// Coût de revient = coût moyen pondéré (CMUP), recalculé à chaque achat.
  final double prixAchat;
  final double prixVente;

  /// Dernier prix payé au fournisseur (null si aucun achat enregistré).
  final double? dernierPrixAchat;
  final double stockMinimum;
  final double stockTotal;
  final DateTime dateCreation;
  final bool actif;
  final double tauxTvaDefaut;

  /// Description libre optionnelle (notes, détails produit...).
  final String? description;

  /// Code-barres / ISBN (forme canonique, voir `canoniserCodeBarres`).
  final String? codeBarres;

  /// Renseigné quand l'article a été trouvé par le code-barres d'un de ses
  /// lots (carton…) : la ligne de vente est alors créée dans ce lot.
  final Conditionnement? conditionnementScanne;

  const ArticleEntity({
    required this.id,
    required this.code,
    required this.nom,
    this.categorieId,
    this.categorieNom,
    required this.prixAchat,
    required this.prixVente,
    required this.stockMinimum,
    required this.stockTotal,
    required this.dateCreation,
    required this.actif,
    this.tauxTvaDefaut = 18,
    this.description,
    this.codeBarres,
    this.dernierPrixAchat,
    this.conditionnementScanne,
  });

  /// Même article, trouvé par le code-barres du lot [c].
  ArticleEntity scanneDans(Conditionnement c) => ArticleEntity(
        id: id,
        code: code,
        nom: nom,
        categorieId: categorieId,
        categorieNom: categorieNom,
        prixAchat: prixAchat,
        prixVente: prixVente,
        stockMinimum: stockMinimum,
        stockTotal: stockTotal,
        dateCreation: dateCreation,
        actif: actif,
        tauxTvaDefaut: tauxTvaDefaut,
        description: description,
        codeBarres: codeBarres,
        dernierPrixAchat: dernierPrixAchat,
        conditionnementScanne: c,
      );

  ArticleEntity copyWith({
    String? code,
    String? nom,
    double? prixAchat,
    double? prixVente,
    double? stockMinimum,
    String? codeBarres,
    int? categorieId,
  }) =>
      ArticleEntity(
        id: id,
        code: code ?? this.code,
        nom: nom ?? this.nom,
        categorieId: categorieId ?? this.categorieId,
        // Nom de l'ancienne catégorie : faux si elle change.
        categorieNom: categorieId == null ? categorieNom : null,
        prixAchat: prixAchat ?? this.prixAchat,
        prixVente: prixVente ?? this.prixVente,
        stockMinimum: stockMinimum ?? this.stockMinimum,
        stockTotal: stockTotal,
        dateCreation: dateCreation,
        actif: actif,
        tauxTvaDefaut: tauxTvaDefaut,
        description: description,
        codeBarres: codeBarres ?? this.codeBarres,
        dernierPrixAchat: dernierPrixAchat,
      );

  /// Stock totalement épuisé (0 unité).
  bool get estEnRuptureTotale => stockTotal <= 0;

  /// Stock sous le seuil minimum mais pas encore épuisé.
  bool get estEnAlerteFaible =>
      !estEnRuptureTotale && stockTotal <= stockMinimum;

  /// Conservé pour compatibilité : vrai dès que le stock atteint ou
  /// passe sous le seuil minimum (faible OU rupture).
  bool get enRupture => stockTotal <= stockMinimum;

  /// Niveau d'alerte : 'rupture' | 'faible' | 'normal'.
  String get niveauAlerte {
    if (estEnRuptureTotale) return 'rupture';
    if (estEnAlerteFaible) return 'faible';
    return 'normal';
  }

  double get margeUnitaire => prixVente - prixAchat;
}

import 'document_type.dart';

/// Données d'entrée pour créer une nouvelle pièce commerciale.
class DocumentInput {
  final DocumentType type;
  final int storeId;
  final int? clientId;
  final DateTime dateDocument;
  final double remiseGlobalePct;
  final List<DocumentLigneInput> lignes;
  final String? notes;
  final String? referenceExterne;
  final String? conditionsReglement;
  final int? createdById;
  final String? createdByNom;
  final int? parentDocumentId;

  const DocumentInput({
    required this.type,
    required this.storeId,
    this.clientId,
    required this.dateDocument,
    this.remiseGlobalePct = 0,
    required this.lignes,
    this.notes,
    this.referenceExterne,
    this.conditionsReglement,
    this.createdById,
    this.createdByNom,
    this.parentDocumentId,
  });
}

/// Données d'une ligne de pièce commerciale.
///
/// [quantite] et [prixUnitaireHt] sont TOUJOURS exprimés dans l'unité de
/// base de l'article (c'est ce qui sort du stock). Une ligne vendue par
/// lot (2 cartons de 50 à 3 250 F) est enregistrée comme 100 unités à
/// 65 F, avec [conditionnement] = « Carton » et [facteurConditionnement]
/// = 50 pour la réafficher et l'imprimer « 2 Carton à 3 250 ».
class DocumentLigneInput {
  final int articleId;
  final String articleCode;
  final String articleNom;
  final double quantite;
  final double prixUnitaireHt;
  final double tauxTva;
  final double remiseLignePct;
  final String? notesLigne;

  /// Lot choisi (« Carton »…), null = vente à l'unité de base.
  final String? conditionnement;

  /// Unités de base par lot (1 = vente à l'unité).
  final double facteurConditionnement;

  const DocumentLigneInput({
    required this.articleId,
    required this.articleCode,
    required this.articleNom,
    required this.quantite,
    required this.prixUnitaireHt,
    required this.tauxTva,
    this.remiseLignePct = 0,
    this.notesLigne,
    this.conditionnement,
    this.facteurConditionnement = 1,
  });

  /// Vendue par lot (carton, paquet…) plutôt qu'à l'unité de base.
  bool get estParLot => conditionnement != null;

  /// Quantité telle que saisie : nombre de lots (2 cartons).
  double get quantiteSaisie => quantite / facteurConditionnement;

  /// Prix tel que saisi : prix d'un lot (3 250 F le carton).
  double get prixSaisi => prixUnitaireHt * facteurConditionnement;

  /// Change de conditionnement en gardant le nombre de lots saisi :
  /// 2 Pièce → 2 Carton. [prixLot] = prix du nouveau lot.
  DocumentLigneInput avecConditionnement(
    String? libelle,
    double facteur, {
    required double prixLot,
  }) {
    final f = libelle == null ? 1.0 : facteur;
    return DocumentLigneInput(
      articleId: articleId,
      articleCode: articleCode,
      articleNom: articleNom,
      quantite: quantiteSaisie * f,
      prixUnitaireHt: prixLot / f,
      tauxTva: tauxTva,
      remiseLignePct: remiseLignePct,
      notesLigne: notesLigne,
      conditionnement: libelle,
      facteurConditionnement: f,
    );
  }

  /// Nouvelle saisie (nombre de lots, prix d'un lot) convertie en unités
  /// de base.
  DocumentLigneInput avecSaisie({double? lots, double? prixLot}) => copyWith(
        quantite: lots == null ? null : lots * facteurConditionnement,
        prixUnitaireHt:
            prixLot == null ? null : prixLot / facteurConditionnement,
      );

  DocumentLigneInput copyWith({
    int? articleId,
    String? articleCode,
    String? articleNom,
    double? quantite,
    double? prixUnitaireHt,
    double? tauxTva,
    double? remiseLignePct,
    String? notesLigne,
  }) =>
      DocumentLigneInput(
        articleId: articleId ?? this.articleId,
        articleCode: articleCode ?? this.articleCode,
        articleNom: articleNom ?? this.articleNom,
        quantite: quantite ?? this.quantite,
        prixUnitaireHt: prixUnitaireHt ?? this.prixUnitaireHt,
        tauxTva: tauxTva ?? this.tauxTva,
        remiseLignePct: remiseLignePct ?? this.remiseLignePct,
        notesLigne: notesLigne ?? this.notesLigne,
        conditionnement: conditionnement,
        facteurConditionnement: facteurConditionnement,
      );
}

/// Données pour enregistrer un paiement sur un document.
class DocumentPaiementInput {
  final double montant;
  final DateTime datePaiement;
  final String modePaiement;
  final String? reference;
  final int? avoirDocumentId;

  const DocumentPaiementInput({
    required this.montant,
    required this.datePaiement,
    required this.modePaiement,
    this.reference,
    this.avoirDocumentId,
  });
}

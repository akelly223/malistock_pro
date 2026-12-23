import '../entities/commercial_document.dart';
import '../entities/document_type.dart';
import '../entities/document_input.dart';

abstract class CommercialDocumentRepository {
  // ── Lecture ───────────────────────────────────────────────────────────────

  Future<List<DocumentEntity>> getParType(DocumentType type);

  /// Liste des ventes (factures + factures comptabilisées), une ligne
  /// par vente : une facture 'transforme' est exclue au profit du
  /// document qui l'a remplacée (comptabilisée ou transformée en chaîne).
  Future<List<DocumentEntity>> getVentes();

  Future<List<DocumentEntity>> getParTypeEtStatut(
      DocumentType type, DocumentStatut statut);

  /// Retourne le document avec ses lignes et paiements.
  Future<DocumentEntity?> getParId(int id);

  Future<List<DocumentEntity>> getParClient(int clientId);

  /// Retourne les documents enfants (issus d'une transformation depuis [parentId]).
  Future<List<DocumentEntity>> getEnfants(int parentId);

  // ── Création / modification ───────────────────────────────────────────────

  /// Crée un nouveau document en statut 'brouillon'.
  /// Retourne l'id du document créé.
  Future<int> creer(DocumentInput input);

  /// Crée une vente comptoir en un seul geste : le document est créé
  /// directement en statut 'valide', le stock est décrémenté (sauf si
  /// [input] provient d'une transformation, càd `parentDocumentId` non
  /// nul — le stock a alors déjà été décrémenté par le document source),
  /// et le paiement initial est enregistré. Réservé à la création directe
  /// d'une facture (pas à la chaîne documentaire Proforma/BC/BL/Avoir).
  /// Lance [StockInsuffisantException] si le stock est insuffisant.
  /// Retourne l'id du document créé.
  Future<int> creerVenteRapide(
    DocumentInput input, {
    required double montantPayeInitial,
    String? modePaiementInitial,
    required int userId,
    required String userNom,
  });

  /// Met à jour les lignes d'un document brouillon.
  /// Lance [DocumentVerrouillException] si le document n'est pas en brouillon.
  Future<void> mettreAJourLignes(
      int docId, List<DocumentLigneInput> lignes, String numero);

  // ── Cycle de vie ──────────────────────────────────────────────────────────

  /// Crée un document directement en statut 'valide' (bouton « Imprimer… »
  /// de l'écran de vente, pour Proforma / BC / BL).
  /// Pour un BL : lance [StockInsuffisantException] si le stock manque,
  /// sinon le stock sort à la validation. Retourne l'id créé.
  Future<int> creerValide(
    DocumentInput input, {
    required int userId,
    required String userNom,
  });

  /// Valide le document (brouillon → valide).
  /// Pour un BL ou BR validé, applique automatiquement l'impact stock.
  Future<void> valider(int id, {required int userId, required String userNom});

  /// Annule le document.
  /// Si un BL validé est annulé, reverse l'impact stock.
  Future<void> annuler(int id,
      {required int userId, required String userNom, required String motif});

  /// Modifie une vente validée mais pas encore comptabilisée
  /// ([DocumentEntity.estVenteModifiable]) : remplace ses lignes et son
  /// en-tête, réajuste le stock article par article (différence seulement)
  /// et ramène le montant payé au nouveau total s'il le dépasse.
  ///
  /// Retourne le montant à rendre au client (0 si rien à rendre).
  /// Lève DocumentVerrouillException si la vente n'est plus modifiable,
  /// StockInsuffisantException si une quantité ajoutée dépasse le stock.
  Future<double> modifierVente(
    int docId,
    DocumentInput input, {
    required int userId,
    required String userNom,
  });

  /// Règlement d'une vente depuis l'écran de saisie (bouton « Règlement »,
  /// comme Sage). [montantRecu] au-delà du reste à payer = monnaie rendue :
  /// seul le reste est encaissé. Un premier règlement qui solde la vente est
  /// traité comme une vente payée comptant (pas de reçu, mouvement de caisse
  /// « vente ») ; sinon c'est un paiement ordinaire avec reçu.
  ///
  /// Retourne le montant à rendre au client.
  Future<double> reglerVente(
    int docId, {
    required double montantRecu,
    required String modePaiement,
    required int userId,
    required String userNom,
  });

  /// « Imprimer… » d'une vente déjà enregistrée sous un autre type
  /// (Proforma, BC, BL) : la facture [factureId], non réglée, est annulée
  /// (stock remis) et la pièce [input] est créée validée à sa place.
  /// Retourne l'id de la nouvelle pièce.
  Future<int> remplacerVenteParPiece(
    int factureId,
    DocumentInput input, {
    required int userId,
    required String userNom,
  });

  /// Comptabilise une facture validée (facture → facture_comptabilisee).
  Future<void> comptabiliser(int id,
      {required int userId, required String userNom});

  // ── Transformation ────────────────────────────────────────────────────────

  /// Transforme un document validé en pièce de type [cibleType].
  ///
  /// [quantitesParLigneId] permet un BL partiel : map ligneId → quantite.
  /// Si null, toutes les lignes sont reprises à leur quantité originale.
  Future<DocumentEntity> transformer({
    required int sourceId,
    required DocumentType cibleType,
    required int userId,
    required String userNom,
    Map<int, double>? quantitesParLigneId,
  });

  // ── Paiements ─────────────────────────────────────────────────────────────

  Future<void> enregistrerPaiement(
    int docId,
    DocumentPaiementInput paiement, {
    required int userId,
    required String userNom,
  });

  // ── TVA ───────────────────────────────────────────────────────────────────

  Future<List<TvaRateEntity>> getTauxTvaActifs();
}

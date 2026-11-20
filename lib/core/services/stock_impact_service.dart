import 'package:drift/drift.dart';
import '../../data/local/database.dart';
import '../../domain/entities/commercial_document.dart';
import '../../domain/entities/document_type.dart';

/// Applique ou reverse les impacts de stock liés aux pièces commerciales.
///
/// Seuls le BL (sortie) et le BR (entrée) ont un impact stock.
/// Chaque opération est idempotente via la transaction SQLite.
class StockImpactService {
  final AppDatabase _db;

  StockImpactService(this._db);

  /// Décrémente le stock pour chaque ligne du BL.
  /// Appelé lors de la validation d'un bon de livraison.
  Future<void> appliquerSortieBonLivraison(
      DocumentEntity bl, int userId) async {
    assert(bl.type == DocumentType.bonLivraison,
        'appliquerSortieBonLivraison appelé sur ${bl.type.libelle}');

    for (final ligne in bl.lignes) {
      await _db.articlesDao.adjustStock(
        articleId: ligne.articleId,
        storeId: bl.storeId,
        delta: -ligne.quantite,
      );
      await _db.stockDao.createMovement(
        StockMovementsCompanion.insert(
          articleId: ligne.articleId,
          storeId: bl.storeId,
          typeMouvement: 'sortie',
          quantite: ligne.quantite,
          reference: Value('BL:${bl.numero}'),
          userId: userId,
        ),
      );
    }
  }

  /// Reverse la sortie stock d'un BL (lors de son annulation).
  Future<void> reverserSortieBonLivraison(DocumentEntity bl, int userId) async {
    assert(bl.type == DocumentType.bonLivraison);

    for (final ligne in bl.lignes) {
      await _db.articlesDao.adjustStock(
        articleId: ligne.articleId,
        storeId: bl.storeId,
        delta: ligne.quantite,
      );
      await _db.stockDao.createMovement(
        StockMovementsCompanion.insert(
          articleId: ligne.articleId,
          storeId: bl.storeId,
          typeMouvement: 'entree',
          quantite: ligne.quantite,
          reference: Value('BL-ANNULE:${bl.numero}'),
          userId: userId,
        ),
      );
    }
  }

  /// Reverse le stock d'une vente comptoir directe (facture créée déjà
  /// validée par `creerVenteRapide`, sans BL en amont). Ce cas ne passe pas
  /// par [DocumentType.impacteStockValidation] : le stock est décrémenté à
  /// la création avec `reference == numéro du document` (pas de préfixe,
  /// contrairement aux mouvements BL/BR). On cible donc les mouvements de
  /// sortie réellement enregistrés pour ce document plutôt que de
  /// recalculer depuis ses lignes — no-op si le document n'a jamais
  /// décrémenté le stock lui-même (facture normale, issue d'un BL, etc.).
  ///
  /// Une vente modifiée avant comptabilisation (`modifierVente`) ajoute des
  /// mouvements d'ajustement sous la même référence : 'sortie' si une
  /// quantité a augmenté, 'entree' si un article a été retiré. On reverse
  /// donc le SOLDE NET (sorties − entrées) par article et magasin, sinon un
  /// article retiré puis la vente annulée reviendrait deux fois en stock.
  Future<void> reverserVenteDirecte(DocumentEntity doc, int userId) async {
    final mouvements = await _db.stockDao.getMovementsByReference(doc.numero);

    final soldes = <(int, int), double>{};
    for (final m in mouvements) {
      final signe = switch (m.typeMouvement) {
        'sortie' => 1.0,
        'entree' => -1.0,
        _ => 0.0,
      };
      final cle = (m.articleId, m.storeId);
      soldes[cle] = (soldes[cle] ?? 0) + signe * m.quantite;
    }

    for (final entry in soldes.entries) {
      final (articleId, storeId) = entry.key;
      final quantite = entry.value;
      if (quantite <= 0) continue;
      await _db.articlesDao.adjustStock(
        articleId: articleId,
        storeId: storeId,
        delta: quantite,
      );
      await _db.stockDao.createMovement(
        StockMovementsCompanion.insert(
          articleId: articleId,
          storeId: storeId,
          typeMouvement: 'entree',
          quantite: quantite,
          reference: Value('VENTE-ANNULEE:${doc.numero}'),
          userId: userId,
        ),
      );
    }
  }

  /// Incrémente le stock pour chaque ligne du BR.
  /// Appelé lors de la validation d'un bon de retour.
  Future<void> appliquerEntreeBonRetour(DocumentEntity br, int userId) async {
    assert(br.type == DocumentType.bonRetour);

    for (final ligne in br.lignes) {
      await _db.articlesDao.adjustStock(
        articleId: ligne.articleId,
        storeId: br.storeId,
        delta: ligne.quantite,
      );
      await _db.stockDao.createMovement(
        StockMovementsCompanion.insert(
          articleId: ligne.articleId,
          storeId: br.storeId,
          typeMouvement: 'entree',
          quantite: ligne.quantite,
          reference: Value('BR:${br.numero}'),
          userId: userId,
        ),
      );
    }
  }
}

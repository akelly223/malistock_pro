import 'package:drift/drift.dart';
import '../local/database.dart';
import '../local/tables/purchases_table.dart';
import '../local/tables/payments_table.dart';
import '../local/tables/stock_movements_table.dart';
import '../../domain/entities/purchase.dart';
import '../../domain/entities/purchase_cart_item_input.dart';
import '../../domain/repositories/purchase_repository.dart';
import '../../core/constants/db_constants.dart';
import '../../core/utils/cmup_calculator.dart';

class PurchaseRepositoryImpl implements PurchaseRepository {
  final AppDatabase db;

  PurchaseRepositoryImpl(this.db);

  /// Lit le stock total et le coût (CMUP) actuels d'un article.
  Future<({double stock, double cout})> _stockEtCout(int articleId) async {
    final row = await db.customSelect(
      'SELECT stock_total, prix_achat FROM articles WHERE id = ?',
      variables: [Variable.withInt(articleId)],
    ).getSingleOrNull();
    return (
      stock: (row?.data['stock_total'] as num?)?.toDouble() ?? 0,
      cout: (row?.data['prix_achat'] as num?)?.toDouble() ?? 0,
    );
  }

  /// Entrée en stock par achat, logique Sage : le coût de l'article devient
  /// le coût moyen pondéré (CMUP) et le dernier prix d'achat est mémorisé.
  /// À appeler AVANT `adjustStock` (le stock lu doit être celui d'avant).
  Future<void> _appliquerEntreeCmup(
      int articleId, double quantite, double prixUnitaire) async {
    final actuel = await _stockEtCout(articleId);
    final cout = CmupCalculator.apresEntree(
      stockAvant: actuel.stock,
      coutAvant: actuel.cout,
      quantite: quantite,
      prixUnitaire: prixUnitaire,
    );
    await db.customStatement(
      'UPDATE articles SET prix_achat = ?, dernier_prix_achat = ? WHERE id = ?',
      [cout, prixUnitaire, articleId],
    );
  }

  /// Annule l'effet d'une entrée sur le CMUP (modification d'un achat
  /// déjà reçu). À appeler AVANT le `adjustStock` négatif.
  Future<void> _annulerEntreeCmup(
      int articleId, double quantite, double prixUnitaire) async {
    final actuel = await _stockEtCout(articleId);
    final cout = CmupCalculator.apresAnnulationEntree(
      stockAvant: actuel.stock,
      coutAvant: actuel.cout,
      quantite: quantite,
      prixUnitaire: prixUnitaire,
    );
    await db.customStatement(
      'UPDATE articles SET prix_achat = ? WHERE id = ?',
      [cout, articleId],
    );
  }

  double _calculerTotal(
      List<PurchaseCartItemInput> items, double remiseGlobale) {
    final sousTotal = items.fold<double>(0, (s, i) => s + i.totalLigne);
    final total = sousTotal - remiseGlobale;
    return total < 0 ? 0 : total;
  }

  /// Lots achetés (colonnes hors schéma Drift, v27) : ligneId → (libellé,
  /// facteur), pour les seules lignes achetées par lot.
  Future<Map<int, (String, double)>> _lots(int purchaseId) async {
    final rows = await db.customSelect(
      'SELECT id, conditionnement, facteur_conditionnement FROM purchase_items '
      'WHERE purchase_id = ? AND conditionnement IS NOT NULL',
      variables: [Variable.withInt(purchaseId)],
    ).get();
    return {
      for (final r in rows)
        r.read<int>('id'): (
          r.read<String>('conditionnement'),
          r.readNullable<double>('facteur_conditionnement') ?? 1,
        ),
    };
  }

  /// Note le lot des lignes [items] de l'achat, insérées dans cet ordre.
  Future<void> _enregistrerLots(
      int purchaseId, List<PurchaseCartItemInput> items) async {
    if (!items.any((i) => i.estParLot)) return;
    final ids = await db.customSelect(
      'SELECT id FROM purchase_items WHERE purchase_id = ? ORDER BY id',
      variables: [Variable.withInt(purchaseId)],
    ).get();
    for (var i = 0; i < items.length && i < ids.length; i++) {
      if (!items[i].estParLot) continue;
      await db.customStatement(
        'UPDATE purchase_items SET conditionnement = ?, '
        'facteur_conditionnement = ? WHERE id = ?',
        [
          items[i].conditionnement,
          items[i].facteurConditionnement,
          ids[i].read<int>('id'),
        ],
      );
    }
  }

  Future<PurchaseEntity> _toEntity(Purchase purchase) async {
    final itemRows = await db.purchasesDao.getItemsForPurchase(purchase.id);
    final lots = await _lots(purchase.id);
    final items = <PurchaseItemEntity>[];
    for (final it in itemRows) {
      final article = await db.articlesDao.getArticleById(it.articleId);
      final lot = lots[it.id];
      items.add(PurchaseItemEntity(
        id: it.id,
        purchaseId: it.purchaseId,
        articleId: it.articleId,
        articleNom: article?.nom ?? '???',
        quantite: it.quantite,
        prixAchatUnitaire: it.prixAchatUnitaire,
        totalLigne: it.totalLigne,
        conditionnement: lot?.$1,
        facteurConditionnement: lot?.$2 ?? 1,
      ));
    }
    final supplier = await db.suppliersDao.getSupplierById(purchase.supplierId);
    final store = await db.storesDao.getStoreById(purchase.storeId);
    final user = await db.usersDao.getUserById(purchase.userId);
    final modifiePar = purchase.modifieParUserId != null
        ? await db.usersDao.getUserById(purchase.modifieParUserId!)
        : null;

    return PurchaseEntity(
      id: purchase.id,
      numero: purchase.numero,
      supplierId: purchase.supplierId,
      supplierNom: supplier?.nom,
      supplierTelephone: supplier?.telephone,
      supplierAdresse: supplier?.adresse,
      storeId: purchase.storeId,
      storeNom: store?.nom,
      userId: purchase.userId,
      userNom: user?.nom,
      dateCreation: purchase.dateCreation,
      totalHt: purchase.totalHt,
      remiseGlobale: purchase.remiseGlobale,
      totalFinal: purchase.totalFinal,
      montantPaye: purchase.montantPaye,
      statutPaiement: purchase.statutPaiement,
      statut: purchase.statut,
      dateModification: purchase.dateModification,
      modifieParNom: modifiePar?.nom,
      items: items,
    );
  }

  @override
  Future<List<PurchaseEntity>> getAllPurchases() async {
    final purchases = await db.purchasesDao.getAllPurchases();
    final result = <PurchaseEntity>[];
    for (final p in purchases) {
      result.add(await _toEntity(p));
    }
    return result;
  }

  @override
  Future<PurchaseEntity?> getPurchaseById(int id) async {
    final purchase = await db.purchasesDao.getPurchaseById(id);
    return purchase == null ? null : _toEntity(purchase);
  }

  @override
  Future<List<PurchaseEntity>> getPurchasesForSupplier(int supplierId) async {
    final purchases = await db.purchasesDao.getPurchasesForSupplier(supplierId);
    final result = <PurchaseEntity>[];
    for (final p in purchases) {
      result.add(await _toEntity(p));
    }
    return result;
  }

  @override
  Future<List<PurchaseEntity>> searchPurchases(String query) async {
    final purchases = await db.purchasesDao.searchPurchases(query);
    final result = <PurchaseEntity>[];
    for (final p in purchases) {
      result.add(await _toEntity(p));
    }
    return result;
  }

  /// Crée un achat fournisseur complet : augmente le stock par
  /// article, recalcule leur coût moyen pondéré (CMUP, logique Sage), enregistre un
  /// mouvement de stock "entrée" par ligne, calcule le statut de
  /// paiement, et enregistre le paiement initial s'il y en a un.
  @override
  Future<int> createPurchase({
    required int supplierId,
    required int storeId,
    required int userId,
    required List<PurchaseCartItemInput> items,
    double remiseGlobale = 0,
    double montantPayeInitial = 0,
    String? modePaiementInitial,
    String statut = 'recu',
  }) async {
    return db.transaction(() async {
      final numero = await db.purchasesDao.generateNextNumero();
      final sousTotal = items.fold<double>(0, (s, i) => s + i.totalLigne);
      final totalFinal = _calculerTotal(items, remiseGlobale);

      String statutPaiement;
      if (montantPayeInitial >= totalFinal && totalFinal > 0) {
        statutPaiement = DbConstants.invoiceStatusPaye;
      } else if (montantPayeInitial > 0) {
        statutPaiement = DbConstants.invoiceStatusPartiel;
      } else {
        statutPaiement = DbConstants.invoiceStatusNonPaye;
      }

      final purchaseId = await db.purchasesDao.createPurchaseWithItems(
        PurchasesCompanion.insert(
          numero: numero,
          supplierId: supplierId,
          storeId: storeId,
          userId: userId,
          totalHt: Value(sousTotal),
          remiseGlobale: Value(remiseGlobale),
          totalFinal: Value(totalFinal),
          montantPaye: Value(montantPayeInitial),
          statutPaiement: Value(statutPaiement),
          statut: Value(statut),
        ),
        items
            .map((i) => PurchaseItemsCompanion.insert(
                  purchaseId: 0, // remplacé par le DAO lors de l'insertion
                  articleId: i.articleId,
                  quantite: i.quantite,
                  prixAchatUnitaire: i.prixAchatUnitaire,
                  totalLigne: i.totalLigne,
                ))
            .toList(),
      );
      await _enregistrerLots(purchaseId, items);

      // Un bon de commande n'impacte pas encore le stock : ça n'aura
      // lieu qu'à la réception (voir receptionnerCommande).
      if (statut == DbConstants.purchaseStatutRecu) {
        // Augmente le stock, trace chaque entrée, et met à jour le prix
        // d'achat de référence de l'article.
        for (final item in items) {
          await _appliquerEntreeCmup(
              item.articleId, item.quantite, item.prixAchatUnitaire);
          await db.articlesDao.adjustStock(
            articleId: item.articleId,
            storeId: storeId,
            delta: item.quantite,
          );
          await db.stockDao.createMovement(StockMovementsCompanion.insert(
            articleId: item.articleId,
            storeId: storeId,
            typeMouvement: DbConstants.movementEntree,
            quantite: item.quantite,
            reference: Value(numero),
            userId: userId,
          ));
        }
      }

      // Enregistre le paiement initial s'il y en a un, avec son reçu.
      if (montantPayeInitial > 0 && modePaiementInitial != null) {
        final numeroRecu =
            await db.documentCountersDao.genererProchainNumero('REC');
        await db.paymentsDao.createPayment(PaymentsCompanion.insert(
          purchaseId: Value(purchaseId),
          montant: montantPayeInitial,
          modePaiement: modePaiementInitial,
          userId: userId,
          numeroRecu: Value(numeroRecu),
        ));
      }

      return purchaseId;
    });
  }

  /// Réceptionne un bon de commande : applique l'entrée de stock
  /// (augmentation, mouvement de stock, prix d'achat de référence) et
  /// fait passer le statut à 'recu'. Ne fait rien si l'achat n'est
  /// pas un bon de commande en attente (idempotent en cas de double-clic).
  @override
  Future<void> receptionnerCommande({
    required int purchaseId,
    required int userId,
  }) async {
    final purchase = await db.purchasesDao.getPurchaseById(purchaseId);
    if (purchase == null ||
        purchase.statut != DbConstants.purchaseStatutCommande) {
      return;
    }
    final items = await db.purchasesDao.getItemsForPurchase(purchaseId);

    await db.transaction(() async {
      for (final item in items) {
        await _appliquerEntreeCmup(
            item.articleId, item.quantite, item.prixAchatUnitaire);
        await db.articlesDao.adjustStock(
          articleId: item.articleId,
          storeId: purchase.storeId,
          delta: item.quantite,
        );
        await db.stockDao.createMovement(StockMovementsCompanion.insert(
          articleId: item.articleId,
          storeId: purchase.storeId,
          typeMouvement: DbConstants.movementEntree,
          quantite: item.quantite,
          reference: Value(purchase.numero),
          userId: userId,
        ));
      }

      await db.purchasesDao.marquerCommeRecue(purchaseId);
    });
  }

  @override
  Future<void> updatePurchase({
    required int purchaseId,
    required int supplierId,
    required int storeId,
    required int modifieParUserId,
    required List<PurchaseCartItemInput> items,
    double remiseGlobale = 0,
  }) async {
    final existant = await db.purchasesDao.getPurchaseById(purchaseId);
    if (existant == null) throw Exception('Achat introuvable');

    // Un bon de commande pas encore réceptionné n'a jamais eu d'effet
    // sur le stock : sa modification ne doit donc pas non plus en
    // avoir (voir receptionnerCommande pour l'entrée réelle en stock).
    final impacteStock = existant.statut == DbConstants.purchaseStatutRecu;

    final anciennesLignes =
        await db.purchasesDao.getItemsForPurchase(purchaseId);

    await db.transaction(() async {
      // ÉTAPE 1 : Annulation des effets de l'ancien achat sur le stock.
      // Chaque ancienne quantité est soustraite du magasin d'origine,
      // et un mouvement de sortie de correction est enregistré pour
      // maintenir l'historique traçable.
      if (impacteStock) {
        for (final ancienne in anciennesLignes) {
          await _annulerEntreeCmup(ancienne.articleId, ancienne.quantite,
              ancienne.prixAchatUnitaire);
          await db.articlesDao.adjustStock(
            articleId: ancienne.articleId,
            storeId: existant.storeId, // magasin de l'achat original
            delta: -ancienne.quantite,
          );
          await db.stockDao.createMovement(StockMovementsCompanion.insert(
            articleId: ancienne.articleId,
            storeId: existant.storeId,
            typeMouvement: DbConstants.movementSortie,
            quantite: ancienne.quantite,
            reference: Value('CORRECTION-${existant.numero}'),
            userId: modifieParUserId,
          ));
        }
      }

      // ÉTAPE 2 : Application du nouvel achat.
      final sousTotal = items.fold<double>(0, (s, i) => s + i.totalLigne);
      final totalFinal = _calculerTotal(items, remiseGlobale);

      await db.purchasesDao.updatePurchaseWithItems(
        purchaseId,
        PurchasesCompanion(
          supplierId: Value(supplierId),
          storeId: Value(storeId),
          totalHt: Value(sousTotal),
          remiseGlobale: Value(remiseGlobale),
          totalFinal: Value(totalFinal),
          dateModification: Value(DateTime.now()),
          modifieParUserId: Value(modifieParUserId),
        ),
        items
            .map((i) => PurchaseItemsCompanion.insert(
                  // purchaseId est injecté par updatePurchaseWithItems
                  // via copyWith — on passe 0 ici comme placeholder.
                  purchaseId: 0,
                  articleId: i.articleId,
                  quantite: i.quantite,
                  prixAchatUnitaire: i.prixAchatUnitaire,
                  totalLigne: i.totalLigne,
                ))
            .toList(),
      );
      await _enregistrerLots(purchaseId, items);

      // ÉTAPE 3 : Application des nouvelles entrées de stock.
      if (!impacteStock) return;
      for (final item in items) {
        await _appliquerEntreeCmup(
            item.articleId, item.quantite, item.prixAchatUnitaire);
        await db.articlesDao.adjustStock(
          articleId: item.articleId,
          storeId: storeId,
          delta: item.quantite,
        );
        await db.stockDao.createMovement(StockMovementsCompanion.insert(
          articleId: item.articleId,
          storeId: storeId,
          typeMouvement: DbConstants.movementEntree,
          quantite: item.quantite,
          reference: Value('MOD-${existant.numero}'),
          userId: modifieParUserId,
        ));
      }
    });
  }

  @override
  Future<double> getTotalAchatsForSupplier(int supplierId) async {
    final purchases = await db.purchasesDao.getPurchasesForSupplier(supplierId);
    return purchases.fold<double>(0, (sum, p) => sum + p.totalFinal);
  }

  @override
  Future<void> deletePurchase(int id) async {
    await (db.delete(db.purchases)..where((p) => p.id.equals(id))).go();
  }
}

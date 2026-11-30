import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:malistock_pro/data/local/database.dart';
import 'package:malistock_pro/data/repositories/article_repository_impl.dart';
import 'package:malistock_pro/data/repositories/invoice_repository_impl.dart';
import 'package:malistock_pro/data/repositories/purchase_repository_impl.dart';
import 'package:malistock_pro/domain/entities/cart_item_input.dart';
import 'package:malistock_pro/domain/entities/purchase_cart_item_input.dart';

/// Logique Sage pour un prix d'achat en hausse :
/// - le coût de l'article devient le coût moyen pondéré (CMUP),
/// - le dernier prix payé est mémorisé à part,
/// - chaque vente fige son coût de revient (la marge passée ne bouge plus).
void main() {
  late AppDatabase db;
  late int storeId;
  late int userId;
  late int supplierId;
  late int articleId;

  setUp(() async {
    db = AppDatabase.withExecutor(NativeDatabase.memory());
    storeId =
        await db.into(db.stores).insert(StoresCompanion.insert(nom: 'Boutique'));
    userId = await db.into(db.users).insert(UsersCompanion.insert(
          nom: 'Admin',
          login: 'admin',
          motDePasseHash: 'x',
          role: 'admin',
        ));
    supplierId = await db
        .into(db.suppliers)
        .insert(SuppliersCompanion.insert(nom: 'Fournisseur'));
    articleId = await db.into(db.articles).insert(ArticlesCompanion.insert(
          code: 'A1',
          nom: 'Article',
          prixVente: 1500,
        ));
  });

  tearDown(() => db.close());

  Future<double> coutArticle() async =>
      (await db.articlesDao.getArticleById(articleId))!.prixAchat;

  Future<void> acheter(double qte, double prix) =>
      PurchaseRepositoryImpl(db).createPurchase(
        supplierId: supplierId,
        storeId: storeId,
        userId: userId,
        items: [
          PurchaseCartItemInput(
            articleId: articleId,
            articleNom: 'Article',
            quantite: qte,
            prixAchatUnitaire: prix,
          ),
        ],
      );

  Future<int> vendre(double qte) => InvoiceRepositoryImpl(db).createInvoice(
        storeId: storeId,
        userId: userId,
        items: [
          CartItemInput(
            articleId: articleId,
            articleNom: 'Article',
            quantite: qte,
            prixUnitaire: 1500,
          ),
        ],
        montantPayeInitial: 1500 * qte,
        modePaiementInitial: 'especes',
      );

  Future<double?> coutFigeVente(int invoiceId) async {
    final row = await db.customSelect(
      'SELECT prix_revient_unitaire FROM invoice_items WHERE invoice_id = ?',
      variables: [Variable.withInt(invoiceId)],
    ).getSingle();
    return (row.data['prix_revient_unitaire'] as num?)?.toDouble();
  }

  test('achat plus cher : CMUP + dernier prix mémorisé', () async {
    await acheter(10, 1000);
    expect(await coutArticle(), 1000);

    await acheter(10, 1400);
    expect(await coutArticle(), 1200, reason: '(10×1000 + 10×1400) / 20');

    final entite = await ArticleRepositoryImpl(db).getArticleById(articleId);
    expect(entite!.dernierPrixAchat, 1400);
    expect(entite.prixVente, 1500, reason: 'prix de vente jamais modifié seul');
  });

  test('le coût de revient est figé sur la vente', () async {
    await acheter(10, 1000);
    final vente = await vendre(2);
    expect(await coutFigeVente(vente), 1000);

    // Hausse après la vente : la vente passée garde son coût.
    await acheter(10, 2000);
    expect(await coutFigeVente(vente), 1000);
    expect(await coutArticle(), greaterThan(1000));
  });

  test('modifier un article ne perd pas le dernier prix d\'achat', () async {
    await acheter(5, 1000);
    final repo = ArticleRepositoryImpl(db);
    final article = await repo.getArticleById(articleId);
    await repo.updateArticle(article!.copyWith(prixVente: 1800));
    final apres = await repo.getArticleById(articleId);
    expect(apres!.prixVente, 1800);
    expect(apres.dernierPrixAchat, 1000);
  });
}

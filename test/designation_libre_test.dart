import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:malistock_pro/data/local/database.dart';
import 'package:malistock_pro/data/repositories/commercial_document_repository_impl.dart';
import 'package:malistock_pro/data/repositories/invoice_repository_impl.dart';
import 'package:malistock_pro/domain/entities/cart_item_input.dart';
import 'package:malistock_pro/domain/entities/document_input.dart';
import 'package:malistock_pro/domain/entities/document_type.dart';

/// Désignation libre (demande client, habitude Sage) : article générique
/// « X » avec 5 en stock ; à la vente la ligne est renommée « X1-5Z ».
/// La facture affiche « X1-5Z », le stock de X passe à 4 et le nom de X
/// dans le catalogue ne change pas.
void main() {
  late AppDatabase db;
  late int storeId;
  late int userId;
  late int articleId;

  setUp(() async {
    db = AppDatabase.withExecutor(NativeDatabase.memory());
    storeId = await db.into(db.stores).insert(
          StoresCompanion.insert(nom: 'Boutique'),
        );
    userId = await db.into(db.users).insert(
          UsersCompanion.insert(
            nom: 'Vendeur',
            login: 'vendeur',
            motDePasseHash: 'x',
            role: 'admin',
          ),
        );
    articleId = await db.into(db.articles).insert(
          ArticlesCompanion.insert(
            code: 'X',
            nom: 'Article X',
            prixVente: 1000,
            stockTotal: const Value(5),
          ),
        );
    await db.into(db.articleStocks).insert(
          ArticleStocksCompanion.insert(
            articleId: articleId,
            storeId: storeId,
            quantite: const Value(5),
          ),
        );
  });

  tearDown(() => db.close());

  Future<void> verifierStockEtCatalogue() async {
    final article = await db.articlesDao.getArticleById(articleId);
    expect(article!.nom, 'Article X', reason: 'catalogue inchangé');
    final stock = await (db.select(db.articleStocks)
          ..where((s) => s.articleId.equals(articleId)))
        .getSingle();
    expect(stock.quantite, 4, reason: 'le stock de X est débité');
  }

  test('Nouvelle vente (invoices) : désignation libre conservée', () async {
    final repo = InvoiceRepositoryImpl(db);
    final invoiceId = await repo.createInvoice(
      storeId: storeId,
      userId: userId,
      items: [
        CartItemInput(
          articleId: articleId,
          articleNom: 'X1-5Z',
          quantite: 1,
          prixUnitaire: 1000,
        ),
      ],
      montantPayeInitial: 1000,
      modePaiementInitial: 'especes',
    );

    final facture = await repo.getInvoiceById(invoiceId);
    expect(facture!.items.single.articleNom, 'X1-5Z');
    expect(facture.items.single.articleId, articleId);
    await verifierStockEtCatalogue();
  });

  test('Vente comptoir (documents commerciaux) : désignation libre conservée',
      () async {
    final repo = CommercialDocumentRepositoryImpl(db);
    final docId = await repo.creerVenteRapide(
      DocumentInput(
        type: DocumentType.facture,
        storeId: storeId,
        dateDocument: DateTime.now(),
        lignes: [
          DocumentLigneInput(
            articleId: articleId,
            articleCode: 'X',
            articleNom: 'X1-5Z',
            quantite: 1,
            prixUnitaireHt: 1000,
            tauxTva: 0,
          ),
        ],
        createdById: userId,
        createdByNom: 'Vendeur',
      ),
      montantPayeInitial: 1000,
      modePaiementInitial: 'especes',
      userId: userId,
      userNom: 'Vendeur',
    );

    final doc = await repo.getParId(docId);
    expect(doc!.lignes.single.articleNom, 'X1-5Z');
    await verifierStockEtCatalogue();
  });
}

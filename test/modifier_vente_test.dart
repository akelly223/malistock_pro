import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:malistock_pro/data/local/database.dart';
import 'package:malistock_pro/data/repositories/commercial_document_repository_impl.dart';
import 'package:malistock_pro/domain/entities/document_input.dart';
import 'package:malistock_pro/domain/entities/document_type.dart';
import 'package:malistock_pro/domain/exceptions/document_verrouille_exception.dart';
import 'package:malistock_pro/domain/exceptions/stock_insuffisant_exception.dart';

/// Modification d'une vente validée mais pas encore comptabilisée :
/// ajout / retrait d'articles, changement de quantité, avec réajustement
/// du stock (différence seulement) et du montant payé (trop-perçu rendu).
void main() {
  late AppDatabase db;
  late CommercialDocumentRepositoryImpl repo;
  late int storeId;
  late int userId;
  late int riz; // 10 000 FCFA, stock 20
  late int huile; // 5 000 FCFA, stock 10

  Future<int> creerArticle(
      String code, String nom, double prix, double stock) async {
    final id = await db.into(db.articles).insert(
          ArticlesCompanion.insert(code: code, nom: nom, prixVente: prix),
        );
    await db.articlesDao
        .adjustStock(articleId: id, storeId: storeId, delta: stock);
    return id;
  }

  Future<double> stock(int articleId) =>
      db.articlesDao.getStockForArticleInStore(articleId, storeId);

  DocumentLigneInput ligne(int articleId, double qte) => DocumentLigneInput(
        articleId: articleId,
        articleCode: articleId == riz ? 'RIZ' : 'HUI',
        articleNom: articleId == riz ? 'Riz' : 'Huile',
        quantite: qte,
        prixUnitaireHt: articleId == riz ? 10000 : 5000,
        tauxTva: 0,
      );

  DocumentInput vente(List<DocumentLigneInput> lignes) => DocumentInput(
        type: DocumentType.facture,
        storeId: storeId,
        dateDocument: DateTime.now(),
        lignes: lignes,
        createdById: userId,
        createdByNom: 'Vendeur',
      );

  /// Vente de 2 riz + 2 huiles = 30 000 FCFA, payée en totalité.
  Future<int> venteInitiale() => repo.creerVenteRapide(
        vente([ligne(riz, 2), ligne(huile, 2)]),
        montantPayeInitial: 30000,
        modePaiementInitial: 'especes',
        userId: userId,
        userNom: 'Vendeur',
      );

  setUp(() async {
    db = AppDatabase.withExecutor(NativeDatabase.memory());
    repo = CommercialDocumentRepositoryImpl(db);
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
    riz = await creerArticle('RIZ', 'Riz', 10000, 20);
    huile = await creerArticle('HUI', 'Huile', 5000, 10);
  });

  tearDown(() => db.close());

  test('retirer un article : stock rendu, total baissé, argent à rendre',
      () async {
    final id = await venteInitiale();
    expect(await stock(huile), 8);

    final aRendre = await repo.modifierVente(
      id,
      vente([ligne(riz, 2)]),
      userId: userId,
      userNom: 'Vendeur',
    );

    expect(aRendre, 10000);
    expect(await stock(huile), 10);
    expect(await stock(riz), 18);

    final doc = (await repo.getParId(id))!;
    expect(doc.lignes, hasLength(1));
    expect(doc.totalTtc, 20000);
    expect(doc.montantPaye, 20000);
    expect(doc.statutPaiement, 'paye');
    expect(doc.type, DocumentType.facture);
  });

  test(
      'ajouter un article et augmenter une quantité : stock sorti, reste à payer',
      () async {
    final id = await venteInitiale();

    final aRendre = await repo.modifierVente(
      id,
      vente([ligne(riz, 3), ligne(huile, 2)]),
      userId: userId,
      userNom: 'Vendeur',
    );

    expect(aRendre, 0);
    expect(await stock(riz), 17);
    expect(await stock(huile), 8);

    final doc = (await repo.getParId(id))!;
    expect(doc.totalTtc, 40000);
    expect(doc.montantPaye, 30000);
    expect(doc.statutPaiement, 'partiel');
  });

  test('stock insuffisant : refusé et rien n\'est modifié', () async {
    final id = await venteInitiale();

    await expectLater(
      repo.modifierVente(
        id,
        vente([ligne(riz, 2), ligne(huile, 50)]),
        userId: userId,
        userNom: 'Vendeur',
      ),
      throwsA(isA<StockInsuffisantException>()),
    );

    expect(await stock(huile), 8);
    final doc = (await repo.getParId(id))!;
    expect(doc.totalTtc, 30000);
    expect(doc.lignes, hasLength(2));
  });

  test('facture comptabilisée : modification refusée', () async {
    final id = await venteInitiale();
    await repo.comptabiliser(id, userId: userId, userNom: 'Vendeur');

    await expectLater(
      repo.modifierVente(
        id,
        vente([ligne(riz, 1)]),
        userId: userId,
        userNom: 'Vendeur',
      ),
      throwsA(isA<DocumentVerrouillException>()),
    );
    expect(await stock(riz), 18);
  });

  test('modifier puis annuler : le stock revient exactement au départ',
      () async {
    final id = await venteInitiale();
    // Retire l'huile, passe le riz de 2 à 3.
    await repo.modifierVente(
      id,
      vente([ligne(riz, 3)]),
      userId: userId,
      userNom: 'Vendeur',
    );
    expect(await stock(riz), 17);
    expect(await stock(huile), 10);

    await repo.annuler(id, userId: userId, userNom: 'Vendeur', motif: 'Test');

    expect(await stock(riz), 20);
    expect(await stock(huile), 10);
  });
}

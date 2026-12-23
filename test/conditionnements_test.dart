import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:malistock_pro/core/services/document_printable_mapper.dart';
import 'package:malistock_pro/core/services/purchase_printable_mapper.dart';
import 'package:malistock_pro/data/local/database.dart';
import 'package:malistock_pro/data/repositories/article_repository_impl.dart';
import 'package:malistock_pro/data/repositories/commercial_document_repository_impl.dart';
import 'package:malistock_pro/data/repositories/purchase_repository_impl.dart';
import 'package:malistock_pro/domain/entities/conditionnement.dart';
import 'package:malistock_pro/domain/entities/document_input.dart';
import 'package:malistock_pro/domain/entities/document_type.dart';
import 'package:malistock_pro/domain/entities/purchase_cart_item_input.dart';

/// Vente au détail et en gros : un stylo se vend 75 F l'unité ou 3 250 F
/// le carton de 50 ; le stock reste compté en pièces.
void main() {
  late AppDatabase db;
  late ArticleRepositoryImpl articles;
  late int storeId;
  late int userId;
  late int stylo;

  const carton = Conditionnement(
      libelle: 'Carton', quantite: 50, prixVente: 3250, codeBarres: 'CART50');
  const demi =
      Conditionnement(libelle: 'Demi-carton', quantite: 25, prixVente: 1700);

  Future<double> stock() =>
      db.articlesDao.getStockForArticleInStore(stylo, storeId);

  setUp(() async {
    db = AppDatabase.withExecutor(NativeDatabase.memory());
    articles = ArticleRepositoryImpl(db);
    storeId = await db
        .into(db.stores)
        .insert(StoresCompanion.insert(nom: 'Boutique'));
    userId = await db.into(db.users).insert(UsersCompanion.insert(
          nom: 'Admin',
          login: 'admin',
          motDePasseHash: 'x',
          role: 'admin',
        ));
    stylo = await db.into(db.articles).insert(ArticlesCompanion.insert(
          code: 'STY',
          nom: 'Stylo bleu',
          prixVente: 75,
          codeBarres: const Value('STY1'),
        ));
    await db.articlesDao
        .adjustStock(articleId: stylo, storeId: storeId, delta: 200);
  });

  tearDown(() => db.close());

  test('conditionnements enregistrés puis relus, triés par quantité', () async {
    await articles.enregistrerConditionnements(stylo,
        const ConditionnementsArticle(unite: 'Pièce', liste: [carton, demi]));
    final c = await articles.getConditionnements(stylo);
    expect(c.unite, 'Pièce');
    expect(c.prixUnite, 75);
    expect(c.liste.map((l) => l.libelle), ['Demi-carton', 'Carton']);
    expect(c.liste.last.prixUnitaire, 65);
    expect(c.decrireStock(120), contains('2 Carton'));
  });

  test('code-barres en double refusé', () async {
    expect(
      () => articles.enregistrerConditionnements(
          stylo,
          const ConditionnementsArticle(liste: [
            Conditionnement(
                libelle: 'Carton',
                quantite: 50,
                prixVente: 1,
                codeBarres: 'STY1'),
          ])),
      throwsA(anything),
    );
  });

  test('scan du code-barres du carton : article vendu par carton', () async {
    await articles.enregistrerConditionnements(
        stylo, const ConditionnementsArticle(liste: [carton]));
    final a = await articles.trouverParScan('CART50');
    expect(a?.id, stylo);
    expect(a?.conditionnementScanne?.libelle, 'Carton');
    final unite = await articles.trouverParScan('STY1');
    expect(unite?.conditionnementScanne, isNull);
  });

  test('vente de 2 cartons et 10 pièces : stock en pièces, lot imprimé',
      () async {
    final repo = CommercialDocumentRepositoryImpl(db);
    final ligneBase = DocumentLigneInput(
      articleId: stylo,
      articleCode: 'STY',
      articleNom: 'Stylo bleu',
      quantite: 1,
      prixUnitaireHt: 75,
      tauxTva: 0,
    );
    final cartons = ligneBase
        .avecConditionnement('Carton', 50, prixLot: 3250)
        .avecSaisie(lots: 2, prixLot: 3250);
    final pieces = ligneBase.copyWith(quantite: 10);
    expect(cartons.quantite, 100);

    final id = await repo.creerVenteRapide(
      DocumentInput(
        type: DocumentType.facture,
        storeId: storeId,
        dateDocument: DateTime(2026, 12, 23),
        lignes: [cartons, pieces],
      ),
      montantPayeInitial: 0,
      userId: userId,
      userNom: 'Admin',
    );

    expect(await stock(), 90);
    final doc = (await repo.getParId(id))!;
    expect(doc.totalTtc, 6500 + 750);
    final lot = doc.lignes.firstWhere((l) => l.conditionnement != null);
    expect(lot.conditionnement, 'Carton');
    expect(lot.quantiteSaisie, 2);
    expect(lot.prixSaisi, 3250);

    final imprime = doc.toPrintableDocument().lignes;
    final ligneCarton =
        imprime.firstWhere((l) => l.designation.contains('Carton'));
    expect(ligneCarton.quantite, 2);
    expect(ligneCarton.prixUnitaire, 3250);
    expect(ligneCarton.totalLigne, 6500);
  });

  test('achat de 3 cartons à 2 800 : 150 pièces au coût de 56', () async {
    final supplierId = await db
        .into(db.suppliers)
        .insert(SuppliersCompanion.insert(nom: 'Fournisseur'));
    final repo = PurchaseRepositoryImpl(db);
    final item = PurchaseCartItemInput(
      articleId: stylo,
      articleNom: 'Stylo bleu',
      quantite: 50,
      prixAchatUnitaire: 0,
      conditionnement: 'Carton',
      facteurConditionnement: 50,
    ).avecSaisie(lots: 3, prixLot: 2800);

    final id = await repo.createPurchase(
      supplierId: supplierId,
      storeId: storeId,
      userId: userId,
      items: [item],
    );

    expect(await stock(), 350);
    final achat = (await repo.getPurchaseById(id))!;
    final l = achat.items.single;
    expect(l.quantite, 150);
    expect(l.prixAchatUnitaire, closeTo(56, 1e-9));
    expect(l.conditionnement, 'Carton');
    expect(l.quantiteSaisie, 3);
    expect(l.prixSaisi, closeTo(2800, 1e-6));
    expect(achat.totalFinal, closeTo(8400, 1e-6));
    expect(achat.toPrintableDocument().lignes.single.quantite, 3);
  });

  test('catalogue : créer, modifier, supprimer un conditionnement', () async {
    final depart = await articles.getTypesConditionnement();
    expect(depart.map((t) => t.libelle), contains('Carton'));

    await articles.enregistrerTypeConditionnement('  Colis ', quantite: 25);
    var liste = await articles.getTypesConditionnement();
    final colis = liste.firstWhere((t) => t.libelle == 'Colis');
    expect(colis.quantite, 25);

    expect(() => articles.enregistrerTypeConditionnement('colis'),
        throwsA(isA<Exception>()));

    await articles.enregistrerTypeConditionnement('Colis de 30',
        quantite: 30, id: colis.id);
    liste = await articles.getTypesConditionnement();
    expect(liste.any((t) => t.libelle == 'Colis'), isFalse);
    expect(liste.firstWhere((t) => t.id == colis.id).quantite, 30);

    await articles.supprimerTypeConditionnement(colis.id);
    liste = await articles.getTypesConditionnement();
    expect(liste.any((t) => t.id == colis.id), isFalse);
  });

  test('un nom saisi dans une fiche article rejoint le catalogue', () async {
    await articles.enregistrerConditionnements(
      stylo,
      const ConditionnementsArticle(liste: [
        Conditionnement(libelle: 'Fardeau', quantite: 12, prixVente: 800),
      ]),
    );
    final liste = await articles.getTypesConditionnement();
    expect(liste.map((t) => t.libelle), contains('Fardeau'));
  });
}

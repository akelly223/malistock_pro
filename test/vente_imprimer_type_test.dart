import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:malistock_pro/core/services/document_transformation_service.dart';
import 'package:malistock_pro/data/local/database.dart';
import 'package:malistock_pro/data/repositories/commercial_document_repository_impl.dart';
import 'package:malistock_pro/domain/entities/document_input.dart';
import 'package:malistock_pro/domain/entities/document_type.dart';
import 'package:malistock_pro/domain/exceptions/stock_insuffisant_exception.dart';

/// Écran de vente → « Imprimer… » : la vente est enregistrée directement
/// comme Proforma, Bon de commande ou Bon de livraison, déjà validée
/// (comme dans Sage), sans passer par les transformations successives.
void main() {
  late AppDatabase db;
  late CommercialDocumentRepositoryImpl repo;
  late int storeId;
  late int userId;
  late int riz; // 10 000 FCFA, stock 20

  Future<double> stock() =>
      db.articlesDao.getStockForArticleInStore(riz, storeId);

  DocumentInput vente(DocumentType type, double qte) => DocumentInput(
        type: type,
        storeId: storeId,
        dateDocument: DateTime.now(),
        lignes: [
          DocumentLigneInput(
            articleId: riz,
            articleCode: 'RIZ',
            articleNom: 'Riz',
            quantite: qte,
            prixUnitaireHt: 10000,
            tauxTva: 0,
          ),
        ],
        createdById: userId,
        createdByNom: 'Vendeur',
      );

  Future<int> creerValide(DocumentType type, double qte) => repo.creerValide(
        vente(type, qte),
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
    riz = await db.into(db.articles).insert(
          ArticlesCompanion.insert(code: 'RIZ', nom: 'Riz', prixVente: 10000),
        );
    await db.articlesDao
        .adjustStock(articleId: riz, storeId: storeId, delta: 20);
  });

  tearDown(() => db.close());

  test('bon de livraison : validé, numéroté BL, le stock sort', () async {
    final id = await creerValide(DocumentType.bonLivraison, 3);

    final doc = (await repo.getParId(id))!;
    expect(doc.type, DocumentType.bonLivraison);
    expect(doc.statut, DocumentStatut.valide);
    expect(doc.numero, startsWith('BL-'));
    expect(doc.totalTtc, 30000);
    expect(await stock(), 17);
  });

  test('bon de livraison avec stock insuffisant : refusé, rien créé', () async {
    await expectLater(
      creerValide(DocumentType.bonLivraison, 25),
      throwsA(isA<StockInsuffisantException>()),
    );
    expect(await stock(), 20);
    expect(await db.select(db.commercialDocuments).get(), isEmpty);
  });

  for (final type in [DocumentType.proforma, DocumentType.bonCommande]) {
    test('${type.libelle} : validé, stock inchangé, transformable ensuite',
        () async {
      final id = await creerValide(type, 3);

      final doc = (await repo.getParId(id))!;
      expect(doc.type, type);
      expect(doc.statut, DocumentStatut.valide);
      expect(doc.numero, startsWith('${type.prefixeNumero}-'));
      expect(await stock(), 20);
      expect(
        const DocumentTransformationService().transformationsPossibles(doc),
        isNotEmpty,
      );
    });
  }
}

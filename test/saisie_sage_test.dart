import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:malistock_pro/app/providers/repository_providers.dart';
import 'package:malistock_pro/app/providers/session_provider.dart';
import 'package:malistock_pro/data/local/database.dart';
import 'package:malistock_pro/data/repositories/commercial_document_repository_impl.dart';
import 'package:malistock_pro/domain/entities/commercial_document.dart';
import 'package:malistock_pro/domain/entities/document_input.dart';
import 'package:malistock_pro/domain/entities/document_type.dart';
import 'package:malistock_pro/domain/entities/user.dart';
import 'package:malistock_pro/presentation/commercial_documents/providers/document_form_notifier.dart';

/// Facture « comme Sage » : enregistrée dès le premier article puis à
/// chaque modification, rouverte pour être complétée, réglée à part.
void main() {
  late AppDatabase db;
  late CommercialDocumentRepositoryImpl repo;
  late ProviderContainer container;
  late int storeId;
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

  setUp(() async {
    db = AppDatabase.withExecutor(NativeDatabase.memory());
    repo = CommercialDocumentRepositoryImpl(db);
    storeId = await db.into(db.stores).insert(
          StoresCompanion.insert(nom: 'Boutique'),
        );
    final userId = await db.into(db.users).insert(
          UsersCompanion.insert(
            nom: 'Vendeur',
            login: 'vendeur',
            motDePasseHash: 'x',
            role: 'admin',
          ),
        );
    riz = await creerArticle('RIZ', 'Riz', 10000, 20);
    huile = await creerArticle('HUI', 'Huile', 5000, 10);
    container = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      sessionProvider.overrideWith((ref) => SessionNotifier()
        ..setUser(UserEntity(
            id: userId,
            nom: 'Vendeur',
            login: 'vendeur',
            role: 'admin',
            actif: true,
            dateCreation: DateTime(2026)))),
    ]);
  });

  tearDown(() async {
    container.dispose();
    // Laisse finir l'enregistrement de fermeture avant de fermer la base.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await db.close();
  });

  /// Ouvre l'écran de saisie (nouvelle facture ou facture [id]).
  (DocumentFormNotifier, DocumentFormState Function()) ouvrir([int? id]) {
    final provider = documentFormProvider((DocumentType.facture, id));
    container.listen(provider, (_, __) {});
    return (
      container.read(provider.notifier),
      () => container.read(provider),
    );
  }

  test('enregistrée dès le 1er article, puis à chaque modification', () async {
    final (notifier, etat) = ouvrir();
    notifier.setStore(storeId);
    expect(etat().factureId, isNull);

    notifier.ajouterLigne(ligne(riz, 2), atStart: true);
    expect(await notifier.enregistrerMaintenant(), isTrue);

    final id = etat().factureId!;
    var doc = (await repo.getParId(id))!;
    expect(doc.statut, DocumentStatut.valide);
    expect(doc.totalTtc, 20000);
    expect(doc.montantPaye, 0);
    expect(etat().numeroPiece, doc.numero);
    expect(etat().etatEnregistrement, EtatEnregistrement.enregistre);
    expect(await stock(riz), 18);

    // Ajout d'une ligne + quantité modifiée : même facture, stock réajusté.
    notifier.ajouterLigne(ligne(huile, 1), atStart: true);
    notifier.mettreAJourLigne(1, ligne(riz, 3));
    expect(await notifier.enregistrerMaintenant(), isTrue);
    expect(etat().factureId, id);
    doc = (await repo.getParId(id))!;
    expect(doc.lignes, hasLength(2));
    expect(doc.totalTtc, 35000);
    expect(await stock(riz), 17);
    expect(await stock(huile), 9);
    expect(await repo.getParType(DocumentType.facture), hasLength(1));
  });

  test('enregistrement automatique après une pause de saisie', () async {
    final (notifier, etat) = ouvrir();
    notifier.setStore(storeId);
    notifier.ajouterLigne(ligne(riz, 1), atStart: true);
    await Future<void>.delayed(DocumentFormNotifier.delaiEnregistrement +
        const Duration(milliseconds: 300));
    expect(etat().factureId, isNotNull);
    expect(await stock(riz), 19);
  });

  test('rouverte depuis la liste : on ajoute et on retire des articles',
      () async {
    final id = await repo.creerVenteRapide(
      DocumentInput(
        type: DocumentType.facture,
        storeId: storeId,
        dateDocument: DateTime.now(),
        lignes: [ligne(riz, 2), ligne(huile, 2)],
      ),
      montantPayeInitial: 0,
      userId: 1,
      userNom: 'Vendeur',
    );
    final (notifier, etat) = ouvrir(id);
    // Chargement comme le fait l'écran.
    notifier.setStore(storeId);
    notifier.setMontantDejaPaye(0);
    notifier.ajouterLigne(ligne(riz, 2));
    notifier.ajouterLigne(ligne(huile, 2));
    notifier.terminerChargement();
    expect(notifier.aDesModifications, isFalse);

    notifier.supprimerLigne(1); // retire l'huile
    expect(await notifier.enregistrerMaintenant(), isTrue);
    final doc = (await repo.getParId(id))!;
    expect(doc.lignes.single.articleId, riz);
    expect(doc.totalTtc, 20000);
    expect(await stock(huile), 10);
    expect(etat().estSaisieSage, isTrue);
  });

  test('stock insuffisant : la ligne est refusée, la facture inchangée',
      () async {
    final (notifier, etat) = ouvrir();
    notifier.setStore(storeId);
    notifier.ajouterLigne(ligne(riz, 2), atStart: true);
    await notifier.enregistrerMaintenant();

    notifier.ajouterLigne(ligne(huile, 50), atStart: true);
    expect(await notifier.enregistrerMaintenant(), isFalse);
    expect(etat().error, isNotNull);
    expect(etat().lignes, hasLength(1));
    expect(await stock(huile), 10);
    expect((await repo.getParId(etat().factureId!))!.lignes, hasLength(1));
  });

  test('règlement comptant : facture soldée, monnaie rendue, sans reçu',
      () async {
    final (notifier, etat) = ouvrir();
    notifier.setStore(storeId);
    notifier.ajouterLigne(ligne(riz, 2), atStart: true);

    final aRendre = await notifier.regler(25000, 'especes');
    expect(aRendre, 5000);
    final doc = (await repo.getParId(etat().factureId!))!;
    expect(doc.montantPaye, 20000);
    expect(doc.statutPaiement, 'paye');
    expect(doc.paiements, isEmpty);
    expect(etat().resteAPayer, 0);
  });

  test('règlement partiel puis solde', () async {
    final (notifier, etat) = ouvrir();
    notifier.setStore(storeId);
    notifier.ajouterLigne(ligne(riz, 2), atStart: true);

    expect(await notifier.regler(5000, 'especes'), 0);
    expect(etat().resteAPayer, 15000);
    expect(await notifier.regler(15000, 'mobile_money'), 0);
    final doc = (await repo.getParId(etat().factureId!))!;
    expect(doc.statutPaiement, 'paye');
    expect(doc.paiements, hasLength(2));
  });

  test('facture vidée puis fermée : annulée, stock remis', () async {
    final (notifier, etat) = ouvrir();
    notifier.setStore(storeId);
    notifier.ajouterLigne(ligne(riz, 3), atStart: true);
    await notifier.enregistrerMaintenant();
    final id = etat().factureId!;
    expect(await stock(riz), 17);

    notifier.supprimerLigne(0);
    expect(await notifier.annulerFactureVide(), isTrue);
    expect((await repo.getParId(id))!.statut, DocumentStatut.annule);
    expect(await stock(riz), 20);
  });

  test('« Imprimer… » en proforma : la facture est remplacée', () async {
    final (notifier, etat) = ouvrir();
    notifier.setStore(storeId);
    notifier.ajouterLigne(ligne(riz, 3), atStart: true);
    await notifier.enregistrerMaintenant();
    final factureId = etat().factureId!;

    final proformaId = await notifier.enregistrerSous(DocumentType.proforma);
    expect(proformaId, isNot(factureId));
    expect((await repo.getParId(factureId))!.statut, DocumentStatut.annule);
    expect((await repo.getParId(proformaId!))!.type, DocumentType.proforma);
    expect(await stock(riz), 20);
  });

  test('« Nouvelle » : repart d\'une facture vierge', () async {
    final (notifier, etat) = ouvrir();
    notifier.setStore(storeId);
    notifier.ajouterLigne(ligne(riz, 1), atStart: true);
    await notifier.enregistrerMaintenant();
    notifier.nouvelleSaisie();
    expect(etat().factureId, isNull);
    expect(etat().lignes, isEmpty);
    expect(etat().storeId, storeId);

    notifier.ajouterLigne(ligne(huile, 1), atStart: true);
    await notifier.enregistrerMaintenant();
    expect(await repo.getParType(DocumentType.facture), hasLength(2));
  });
}

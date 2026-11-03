import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:malistock_pro/core/utils/barcode_utils.dart';
import 'package:malistock_pro/core/widgets/article_autocomplete_field.dart';
import 'package:malistock_pro/data/local/database.dart';
import 'package:malistock_pro/data/repositories/article_repository_impl.dart';
import 'package:malistock_pro/data/repositories/inventory_repository_impl.dart';
import 'package:malistock_pro/domain/entities/article.dart';
import 'package:malistock_pro/domain/entities/document_input.dart';
import 'package:malistock_pro/domain/entities/document_type.dart';
import 'package:malistock_pro/domain/repositories/article_repository.dart';
import 'package:malistock_pro/presentation/commercial_documents/providers/document_form_notifier.dart';

/// Scan douchette (ISBN / code-barres) : normalisation, recherche
/// exacte, unicité, comptage d'inventaire, cumul de quantité à la vente
/// et validation par Entrée dans le champ article.
void main() {
  group('barcode_utils', () {
    test('normalise tirets, espaces et décimale Excel', () {
      expect(normaliserCodeBarres(' 978-2-07-061275-8 '), '9782070612758');
      expect(normaliserCodeBarres('9782070612758.0'), '9782070612758');
      expect(normaliserCodeBarres('0-8044-2957-x'), '080442957X');
    });

    test('ISBN-10 valide converti en ISBN-13, invalide ignoré', () {
      expect(isbn10VersIsbn13('0306406152'), '9780306406157');
      expect(isbn10VersIsbn13('080442957X'), '9780804429573');
      expect(isbn10VersIsbn13('0306406153'), isNull); // mauvaise clé
      expect(canoniserCodeBarres('0-306-40615-2'), '9780306406157');
      expect(canoniserCodeBarres('9780306406157'), '9780306406157');
      expect(canoniserCodeBarres('  '), isNull);
    });

    test('estCodeBarresProbable distingue code-barres et recherche texte', () {
      expect(estCodeBarresProbable('9780306406157'), isTrue);
      expect(estCodeBarresProbable('0-8044-2957-X'), isTrue);
      expect(estCodeBarresProbable('12345678'), isTrue); // EAN-8
      expect(estCodeBarresProbable('riz'), isFalse);
      expect(estCodeBarresProbable('ART-0001'), isFalse);
      expect(estCodeBarresProbable('1234'), isFalse);
    });
  });

  group('repository', () {
    late AppDatabase db;
    late ArticleRepositoryImpl repo;

    setUp(() {
      db = AppDatabase.withExecutor(NativeDatabase.memory());
      repo = ArticleRepositoryImpl(db);
    });
    tearDown(() => db.close());

    test('trouverParScan : ISBN-13, ISBN-10 équivalent, code article', () async {
      await repo.createArticle(
        code: 'LIV-001',
        nom: 'Une si longue lettre',
        prixAchat: 2000,
        prixVente: 3500,
        stockMinimum: 0,
        codeBarres: '0-306-40615-2',
      );

      final parIsbn13 = await repo.trouverParScan('9780306406157');
      expect(parIsbn13?.nom, 'Une si longue lettre');
      expect(parIsbn13?.codeBarres, '9780306406157'); // stocké canonique
      expect((await repo.trouverParScan('0306406152'))?.code, 'LIV-001');
      expect((await repo.trouverParScan('LIV-001'))?.code, 'LIV-001');
      expect(await repo.trouverParScan('9782070612758'), isNull);
    });

    test('trouverParScan ignore les articles archivés', () async {
      final id = await repo.createArticle(
        code: 'LIV-002',
        nom: 'Archivé',
        prixAchat: 0,
        prixVente: 1000,
        stockMinimum: 0,
        codeBarres: '9782070612758',
      );
      await db.articlesDao.deactivateArticle(id);
      expect(await repo.trouverParScan('9782070612758'), isNull);
    });

    test('code-barres en double refusé, plusieurs articles sans code OK',
        () async {
      await repo.createArticle(
        code: 'A',
        nom: 'Premier',
        prixAchat: 0,
        prixVente: 1,
        stockMinimum: 0,
        codeBarres: '9782070612758',
      );
      await repo.createArticle(
          code: 'B', nom: 'Sans 1', prixAchat: 0, prixVente: 1, stockMinimum: 0);
      final idC = await repo.createArticle(
          code: 'C', nom: 'Sans 2', prixAchat: 0, prixVente: 1, stockMinimum: 0);

      expect(
        () => repo.createArticle(
          code: 'D',
          nom: 'Doublon',
          prixAchat: 0,
          prixVente: 1,
          stockMinimum: 0,
          codeBarres: '978-2-07-061275-8',
        ),
        throwsA(isA<CodeBarresDejaUtiliseException>()),
      );

      final c = (await repo.getArticleById(idC))!;
      expect(
        () => repo.updateArticle(c.copyWith(codeBarres: '9782070612758')),
        throwsA(isA<CodeBarresDejaUtiliseException>()),
      );
      // Réenregistrer son propre code-barres reste permis.
      final a = (await repo.getArticleByCode('A'))!;
      await repo.updateArticle(a.copyWith(nom: 'Premier modifié'));
      expect((await repo.trouverParScan('9782070612758'))?.nom,
          'Premier modifié');
    });

    test('inventaire : chaque scan ajoute 1 et recalcule l\'écart', () async {
      final storeId = await db
          .into(db.stores)
          .insert(StoresCompanion.insert(nom: 'Librairie'));
      final userId = await db.into(db.users).insert(UsersCompanion.insert(
          nom: 'Admin', login: 'admin', motDePasseHash: 'x', role: 'admin'));
      final articleId = await repo.createArticle(
        code: 'LIV-003',
        nom: 'Les Soleils des indépendances',
        prixAchat: 0,
        prixVente: 4000,
        stockMinimum: 0,
        codeBarres: '9782070612758',
      );
      await db.articlesDao
          .adjustStock(articleId: articleId, storeId: storeId, delta: 5);

      final invRepo = InventoryRepositoryImpl(db);
      final inventoryId =
          await invRepo.creerInventaire(storeId: storeId, userId: userId);

      var ligne = await invRepo.incrementerComptage(
          inventoryId: inventoryId, articleId: articleId);
      expect(ligne?.stockPhysique, 1);
      expect(ligne?.ecart, -4);

      ligne = await invRepo.incrementerComptage(
          inventoryId: inventoryId, articleId: articleId);
      expect(ligne?.stockPhysique, 2);
      expect(ligne?.ecart, -3);

      expect(
          await invRepo.incrementerComptage(
              inventoryId: inventoryId, articleId: 9999),
          isNull);
    });
  });

  test('vente : un même article scanné deux fois → 1 ligne, quantité 2', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final provider = documentFormProvider((DocumentType.facture, null));
    final sub = container.listen(provider, (_, __) {});
    addTearDown(sub.close);
    final notifier = container.read(provider.notifier);

    const ligne = DocumentLigneInput(
      articleId: 7,
      articleCode: 'LIV-001',
      articleNom: 'Livre',
      quantite: 1,
      prixUnitaireHt: 3500,
      tauxTva: 0,
    );
    notifier.ajouterLigne(ligne, atStart: true, fusionner: true);
    notifier.ajouterLigne(ligne, atStart: true, fusionner: true);

    final lignes = container.read(provider).lignes;
    expect(lignes, hasLength(1));
    expect(lignes.single.input.quantite, 2);
    expect(lignes.single.totaux.totalHt, 7000);

    // Ajout manuel (clic sur une suggestion) : comportement inchangé.
    notifier.ajouterLigne(ligne, atStart: true);
    expect(container.read(provider).lignes, hasLength(2));
  });

  group('ArticleAutocompleteField + Entrée', () {
    final livre = ArticleEntity(
      id: 1,
      code: 'LIV-001',
      nom: 'Livre scanné',
      prixAchat: 0,
      prixVente: 3500,
      stockMinimum: 0,
      stockTotal: 3,
      dateCreation: DateTime(2026),
      actif: true,
      codeBarres: '9780306406157',
    );

    Future<void> pump(
      WidgetTester tester, {
      required void Function(ArticleEntity) onSelected,
      void Function(ArticleEntity)? onScanSelected,
      Future<ArticleEntity?> Function(BuildContext, String)? onCreateArticle,
    }) =>
        tester.pumpWidget(ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ArticleAutocompleteField(
                label: 'Article',
                onSearch: (_) async => const [],
                onSelected: onSelected,
                onScanSelected: onScanSelected,
                onCreateArticle: onCreateArticle,
                onScan: (saisie) async =>
                    canoniserCodeBarres(saisie) == livre.codeBarres
                        ? livre
                        : null,
              ),
            ),
          ),
        ));

    testWidgets('code connu + Entrée → onScanSelected, champ vidé',
        (tester) async {
      final scannes = <ArticleEntity>[];
      final selectionnes = <ArticleEntity>[];
      await pump(tester,
          onSelected: selectionnes.add, onScanSelected: scannes.add);

      await tester.enterText(find.byType(TextField), '9780306406157');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(const Duration(seconds: 1));

      expect(scannes.map((a) => a.id), [1]);
      expect(selectionnes, isEmpty);
      expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          isEmpty);
    });

    testWidgets('ISBN inconnu + Entrée → création proposée avec le code',
        (tester) async {
      String? texteCreation;
      await pump(
        tester,
        onSelected: (_) {},
        onCreateArticle: (context, texte) async {
          texteCreation = texte;
          return null;
        },
      );

      await tester.enterText(find.byType(TextField), '9782070612758');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(const Duration(seconds: 1));

      expect(texteCreation, '9782070612758');
    });
  });
}

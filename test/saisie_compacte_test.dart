import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:malistock_pro/app/providers/repository_providers.dart';
import 'package:malistock_pro/app/providers/session_provider.dart';
import 'package:malistock_pro/app/theme/app_theme.dart';
import 'package:malistock_pro/core/widgets/article_autocomplete_field.dart';
import 'package:malistock_pro/core/widgets/document_ligne_tile.dart';
import 'package:malistock_pro/data/local/database.dart';
import 'package:malistock_pro/data/repositories/article_repository_impl.dart';
import 'package:malistock_pro/domain/entities/document_type.dart';
import 'package:malistock_pro/domain/entities/user.dart';
import 'package:malistock_pro/presentation/commercial_documents/document_form_screen.dart';
import 'package:malistock_pro/presentation/purchases/purchase_form_screen.dart';

/// Saisie de vente et d'achat : beaucoup d'articles visibles sans
/// défiler, et aucun débordement sur une petite fenêtre.
void main() {
  late AppDatabase db;

  // La police par défaut des tests est bien plus large qu'une vraie
  // police : les débordements mesurés n'auraient pas de sens.
  setUpAll(() async {
    final dossier = '${Platform.environment['FLUTTER_ROOT']}'
        '/bin/cache/artifacts/material_fonts';
    final police = FontLoader('Inter');
    for (final f in ['roboto-regular.ttf', 'roboto-bold.ttf']) {
      police.addFont(Future.value(
          ByteData.sublistView(File('$dossier/$f').readAsBytesSync())));
    }
    await police.load();
  });

  setUp(() async {
    db = AppDatabase.withExecutor(NativeDatabase.memory());
    final storeId =
        await db.into(db.stores).insert(StoresCompanion.insert(nom: 'Dépôt'));
    final repo = ArticleRepositoryImpl(db);
    for (var i = 1; i <= 12; i++) {
      final id = await repo.createArticle(
        code: 'BLO_$i',
        nom: 'BLOC CUBE RECHARGE $i',
        prixAchat: 500,
        prixVente: 1250000,
        stockMinimum: 0,
      );
      // La facture s'enregistre (et sort le stock) dès le 1er article.
      await db.articlesDao
          .adjustStock(articleId: id, storeId: storeId, delta: 100);
    }
  });
  tearDown(() => db.close());

  Future<void> ouvrir(WidgetTester tester, Widget ecran, Size taille) async {
    tester.view.physicalSize = taille;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        sessionProvider.overrideWith((ref) => SessionNotifier()
          ..setUser(UserEntity(
              id: 1,
              nom: 'Awa',
              login: 'awa',
              role: 'admin',
              actif: true,
              dateCreation: DateTime(2026)))),
      ],
      child: MaterialApp(
        theme: AppTheme.theme,
        locale: const Locale('fr', 'FR'),
        supportedLocales: const [Locale('fr', 'FR')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: ecran,
      ),
    ));
    await tester.pumpAndSettle();
  }

  // Champ de recherche d'article (le client a aussi son champ de saisie).
  final champArticle = find.descendant(
      of: find.byType(ArticleAutocompleteField),
      matching: find.byType(TextField));

  Future<void> ajouter(WidgetTester tester, int i) async {
    await tester.enterText(champArticle, 'recharge $i');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('BLOC CUBE RECHARGE $i').last);
    await tester.pumpAndSettle();
  }

  for (final taille in const [Size(760, 600), Size(1130, 700)]) {
    testWidgets('vente ($taille)', (tester) async {
      await ouvrir(
          tester,
          const DocumentFormScreen(
              type: DocumentType.facture, routePrefix: '/factures'),
          taille);
      for (var i = 8; i >= 1; i--) {
        await ajouter(tester, i);
      }
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Total : '), findsOneWidget);

      if (taille.width > 1000) {
        final visibles = find
            .byType(DocumentLigneTile)
            .evaluate()
            .where((e) =>
                tester.getRect(find.byWidget(e.widget)).bottom <
                taille.height - 70)
            .length;
        expect(visibles, greaterThanOrEqualTo(6));
      }

      await tester.enterText(champArticle, 'recha');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('Nouvel article'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Laisse passer la sauvegarde automatique du brouillon.
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }

  for (final taille in const [Size(900, 600), Size(1130, 700)]) {
    testWidgets('achat ($taille)', (tester) async {
      await ouvrir(tester, const PurchaseFormScreen(), taille);
      for (var i = 8; i >= 1; i--) {
        await ajouter(tester, i);
      }
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }
}

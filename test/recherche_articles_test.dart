import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:malistock_pro/core/widgets/article_autocomplete_field.dart';
import 'package:malistock_pro/data/local/database.dart';
import 'package:malistock_pro/data/repositories/article_repository_impl.dart';
import 'package:malistock_pro/domain/entities/article.dart';

/// Recherche d'articles : un morceau du nom ou du code suffit, où qu'il
/// soit, et aucun article trouvé n'est caché.
void main() {
  group('searchArticles', () {
    late AppDatabase db;
    late ArticleRepositoryImpl repo;

    Future<void> creer(String code, String nom, {String? codeBarres}) =>
        repo.createArticle(
          code: code,
          nom: nom,
          prixAchat: 0,
          prixVente: 100,
          stockMinimum: 0,
          codeBarres: codeBarres,
        );
    Future<List<String>> noms(String q) async =>
        [for (final a in await repo.searchArticles(q)) a.nom];

    setUp(() {
      db = AppDatabase.withExecutor(NativeDatabase.memory());
      repo = ArticleRepositoryImpl(db);
    });
    tearDown(() => db.close());

    test('affiche tous les articles, début, milieu ou fin du nom', () async {
      for (var i = 0; i < 10; i++) {
        await creer('BLO_$i', 'BLOC $i RECHARGE');
      }
      await creer('A1', 'STYLO RECHARGEABLE BLEU');
      await creer('A2', 'RECHARGE ENCRE');
      await creer('A3', 'CAHIER');

      final trouves = await noms('recha');
      expect(trouves, hasLength(12));
      expect(trouves.first, 'RECHARGE ENCRE');
      expect(trouves, isNot(contains('CAHIER')));
      expect(await noms('charge'), hasLength(12));
    });

    test('ignore accents, majuscules et ordre des mots', () async {
      await creer('A1', 'ÉPHÉMÉRIDE Recharge');
      await creer('A2', 'Cahier écolier');
      expect(await noms('ephemeride'), ['ÉPHÉMÉRIDE Recharge']);
      expect(await noms('rech éphé'), ['ÉPHÉMÉRIDE Recharge']);
      expect(await noms('ECOL cah'), ['Cahier écolier']);
      expect(await noms('cahier recharge'), isEmpty);
    });

    test('code : morceau, sans séparateur, code exact en premier', () async {
      await creer('BLO_CRD', 'AAA');
      await creer('BLO_CR', 'ZZZ');
      await creer('X', 'Livre', codeBarres: '9782070612758');
      expect(await noms('blo_cr'), ['ZZZ', 'AAA']);
      expect(await noms('blocr'), ['ZZZ', 'AAA']);
      expect(await noms('crd'), ['AAA']);
      expect(await noms('978-2-07'), ['Livre']);
      expect(await noms('612758'), ['Livre']);
    });

    test('caractères spéciaux sans effet, articles archivés exclus', () async {
      await creer('A1', 'Riz 50% [promo]');
      await creer('A2', 'Riz archivé');
      final archive = (await repo.searchArticles('archive')).single;
      await db.articlesDao.deactivateArticle(archive.id);
      expect(await noms('riz'), ['Riz 50% [promo]']);
      expect(await noms('[promo]'), ['Riz 50% [promo]']);
      expect(await noms('%'), isEmpty);
      expect(await noms('*'), isEmpty);
    });
  });

  group('champ article', () {
    ArticleEntity article(int id) => ArticleEntity(
          id: id,
          code: 'ART-$id',
          nom: 'Recharge $id',
          prixAchat: 0,
          prixVente: 100,
          stockMinimum: 0,
          stockTotal: 1,
          dateCreation: DateTime(2026),
          actif: true,
        );

    Future<List<ArticleEntity>> pump(WidgetTester tester,
        Future<List<ArticleEntity>> Function(String) onSearch) async {
      final choisis = <ArticleEntity>[];
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ArticleAutocompleteField(
              label: 'Article',
              onSearch: onSearch,
              onSelected: choisis.add,
              onScan: (_) async => null,
              onCreateArticle: (_, __) async => null,
            ),
          ),
        ),
      ));
      return choisis;
    }

    testWidgets('Entrée sans attendre affiche quand même la liste',
        (tester) async {
      final choisis =
          await pump(tester, (_) async => [article(1), article(2)]);
      await tester.enterText(find.byType(TextField), 'recha');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.pump();
      expect(find.text('Recharge 1'), findsOneWidget);
      expect(find.text('Recharge 2'), findsOneWidget);
      expect(find.text('Nouvel article'), findsOneWidget);

      await tester.tap(find.text('Recharge 2'));
      await tester.pump();
      expect(choisis.single.id, 2);
    });

    testWidgets('Entrée ne prend jamais une suggestion périmée',
        (tester) async {
      final choisis = await pump(
          tester, (q) async => q == 'recha' ? [article(1)] : [article(2)]);
      await tester.enterText(find.byType(TextField), 'recha');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(find.byType(TextField), 'recharge 2');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.pump();
      expect(choisis.single.id, 2);
    });
  });
}

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:malistock_pro/core/services/article_import_service.dart';
import 'package:malistock_pro/data/local/database.dart';
import 'package:malistock_pro/data/repositories/article_repository_impl.dart';

/// Import d'articles avec unité de base et conditionnements (colonnes 7
/// et 8), par exemple un fichier préparé à partir d'une facture fournisseur.
void main() {
  group('lecture du fichier', () {
    test('8 colonnes : unité et lots, stock vide accepté', () {
      final rows = ArticleImportService.parseContent(
          'STY-BLEU;Papeterie;Stylo bleu;56;75;;Pièce;'
          'Demi-carton:25:1700|Carton:50:3250:6111234567890\n');
      final r = rows.single;
      expect(r.stockInitial, isNull);
      expect(r.unite, 'Pièce');
      expect(
          r.conditionnements.map((c) => (c.libelle, c.quantite, c.prixVente)),
          [('Demi-carton', 25.0, 1700.0), ('Carton', 50.0, 3250.0)]);
      expect(r.conditionnements.last.codeBarres, '6111234567890');
      expect(r.erreurConditionnements, isNull);
    });

    test('anciens fichiers Sage (5 ou 6 colonnes) inchangés', () {
      final rows = ArticleImportService.parseContent(
          'A1\tFam\tArticle 1\t100,000000\t150,000000\n'
          'A2;Fam;Article 2;200;250;12\n');
      expect(rows, hasLength(2));
      expect(rows.every((r) => !r.aConditionnements), isTrue);
      expect(rows.last.stockInitial, 12);
    });

    test('ligne d\'en-tête ignorée, unité seule sans lots', () {
      final rows = ArticleImportService.parseContent(
          'Code;Famille;Désignation;PrixAchat;PrixVente;Stock;Unité;Conditionnements\n'
          'A4;Papeterie;Papier A4;2500;3000;10;Ramette;\n');
      expect(rows.single.unite, 'Ramette');
      expect(rows.single.conditionnements, isEmpty);
    });

    test('lot mal écrit : signalé, article gardé', () {
      final r = ArticleImportService.parseContent(
              'CAH;Papeterie;Cahier;150;200;;Pièce;Paquet:10\n')
          .single;
      expect(r.conditionnements, isEmpty);
      expect(r.erreurConditionnements, contains('Paquet:10'));
    });
  });

  group('import', () {
    late AppDatabase db;
    late ArticleRepositoryImpl repo;
    late ArticleImportService service;

    setUp(() {
      db = AppDatabase.withExecutor(NativeDatabase.memory());
      repo = ArticleRepositoryImpl(db);
      service = ArticleImportService(repo);
    });
    tearDown(() => db.close());

    Future<ArticleImportResult> importer(String contenu,
            {DoublonStrategie doublons = DoublonStrategie.ignorer}) =>
        service.importerArticles(
          rows: ArticleImportService.parseContent(contenu),
          doublonStrategie: doublons,
          importerStock: false,
        );

    test('crée l\'article avec son unité et ses lots', () async {
      final res = await importer('STY;Papeterie;Stylo bleu;56;75;;Pièce;'
          'Demi-carton:25:1700|Carton:50:3250:CART50\n');
      expect(res.importes, 1);
      expect(res.erreurs, isEmpty);

      final article = (await repo.getArticleByCode('STY'))!;
      final c = await repo.getConditionnements(article.id);
      expect(c.unite, 'Pièce');
      expect(c.liste.map((l) => l.libelle), ['Demi-carton', 'Carton']);
      // Le carton se scanne directement.
      expect(
          (await repo.trouverParScan('CART50'))?.conditionnementScanne?.libelle,
          'Carton');
    });

    test('mise à jour : unité seule, les lots existants sont gardés', () async {
      await importer('STY;P;Stylo;56;75;;Pièce;Carton:50:3250\n');
      final res = await importer('STY;P;Stylo;56;80;;Unité;\n',
          doublons: DoublonStrategie.mettreAJour);
      expect(res.misAJour, 1);
      final id = (await repo.getArticleByCode('STY'))!.id;
      final c = await repo.getConditionnements(id);
      expect(c.unite, 'Unité');
      expect(c.liste.single.libelle, 'Carton');
    });

    test(
        'lots refusés (code-barres en double) : article importé, erreur claire',
        () async {
      final res =
          await importer('A;P;Article A;10;20;;Pièce;Carton:10:180:DOUBLE\n'
              'B;P;Article B;10;20;;Pièce;Carton:10:180:DOUBLE\n');
      expect(res.importes, 2);
      expect(res.erreurs.single, contains('(B)'));
      expect(res.erreurs.single, contains('conditionnements refusés'));
      final b = (await repo.getArticleByCode('B'))!;
      expect((await repo.getConditionnements(b.id)).liste, isEmpty);
    });

    test('famille : catégorie créée une fois, retrouvée sans casse', () async {
      await repo.createCategory('Papeterie');
      final res = await importer('A;papeterie;Stylo;56;75\n'
          'B;Informatique;Souris;2000;3000\n'
          'C;INFORMATIQUE;Clavier;4000;6000\n'
          'D;;Divers;10;20\n');
      expect(res.erreurs, isEmpty);
      final cats = {
        for (final c in await repo.getAllCategories()) c.id: c.nom,
      };
      expect(cats.values.toList()..sort(), ['Informatique', 'Papeterie']);
      Future<String?> famille(String code) async =>
          cats[(await repo.getArticleByCode(code))!.categorieId];
      expect(await famille('A'), 'Papeterie');
      expect(await famille('B'), 'Informatique');
      expect(await famille('C'), 'Informatique');
      expect((await repo.getArticleByCode('D'))!.categorieId, isNull);
    });

    test('mise à jour : code-barres et description de l\'article conservés',
        () async {
      await repo.createArticle(
        code: 'STY',
        nom: 'Stylo',
        prixAchat: 50,
        prixVente: 70,
        stockMinimum: 0,
        description: 'Encre bleue',
        codeBarres: '6111234567890',
      );
      final res = await importer('STY;Papeterie;Stylo bleu;56;75\n',
          doublons: DoublonStrategie.mettreAJour);
      expect(res.misAJour, 1);
      final a = (await repo.getArticleByCode('STY'))!;
      expect(a.nom, 'Stylo bleu');
      expect(a.prixVente, 75);
      expect(a.codeBarres, '6111234567890');
      expect(a.description, 'Encre bleue');
      expect(a.categorieId, isNotNull);
    });

    test('lot illisible : article importé sans lots, ligne signalée', () async {
      final res = await importer('CAH;P;Cahier;150;200;;Pièce;Paquet:10\n');
      expect(res.importes, 1);
      expect(res.erreurs.single, contains('sans ses conditionnements'));
      final id = (await repo.getArticleByCode('CAH'))!.id;
      final c = await repo.getConditionnements(id);
      expect(c.unite, 'Pièce');
      expect(c.liste, isEmpty);
    });
  });
}

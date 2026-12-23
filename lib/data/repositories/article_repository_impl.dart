import 'package:drift/drift.dart';
import '../local/database.dart';
import '../local/tables/articles_table.dart';
import '../local/tables/categories_table.dart';
import '../../core/utils/barcode_utils.dart';
import '../../domain/entities/article.dart';
import '../../domain/entities/category.dart';
import '../../domain/entities/conditionnement.dart';

import '../../domain/repositories/article_repository.dart';

class ArticleRepositoryImpl implements ArticleRepository {
  final AppDatabase db;

  ArticleRepositoryImpl(this.db);

  /// `dernier_prix_achat` est une colonne SQL hors schéma Drift (v25) :
  /// lue en SQL direct. Absente (base pas encore migrée) → null.
  Future<double?> _dernierPrixAchat(int articleId) async {
    try {
      final row = await db.customSelect(
        'SELECT dernier_prix_achat FROM articles WHERE id = ?',
        variables: [Variable.withInt(articleId)],
      ).getSingleOrNull();
      return (row?.data['dernier_prix_achat'] as num?)?.toDouble();
    } catch (_) {
      return null;
    }
  }

  Future<Map<int, double>> _derniersPrixAchat() async {
    try {
      final rows = await db
          .customSelect(
            'SELECT id, dernier_prix_achat FROM articles '
            'WHERE dernier_prix_achat IS NOT NULL',
          )
          .get();
      return {
        for (final r in rows)
          r.data['id'] as int: (r.data['dernier_prix_achat'] as num).toDouble(),
      };
    } catch (_) {
      return const {};
    }
  }

  Future<ArticleEntity> _toEntity(Article a) async {
    String? categorieNom;
    if (a.categorieId != null) {
      final cats = await db.articlesDao.getAllCategories();
      categorieNom = cats
          .firstWhere(
            (c) => c.id == a.categorieId,
            orElse: () => Category(id: -1, nom: ''),
          )
          .nom;
      if (categorieNom != null && categorieNom.isEmpty) categorieNom = null;
    }
    return ArticleEntity(
      id: a.id,
      code: a.code,
      nom: a.nom,
      categorieId: a.categorieId,
      categorieNom: categorieNom,
      prixAchat: a.prixAchat,
      prixVente: a.prixVente,
      stockMinimum: a.stockMinimum,
      stockTotal: a.stockTotal,
      dateCreation: a.dateCreation,
      actif: a.actif,
      tauxTvaDefaut: a.tauxTvaDefaut,
      description: a.description,
      codeBarres: a.codeBarres,
      dernierPrixAchat: await _dernierPrixAchat(a.id),
    );
  }

  Future<List<ArticleEntity>> _toEntities(List<Article> list) async {
    final derniers = await _derniersPrixAchat();
    final cats = await db.articlesDao.getAllCategories();
    final catMap = {for (final c in cats) c.id: c.nom};
    return list
        .map((a) => ArticleEntity(
              id: a.id,
              code: a.code,
              nom: a.nom,
              categorieId: a.categorieId,
              categorieNom:
                  a.categorieId != null ? catMap[a.categorieId] : null,
              prixAchat: a.prixAchat,
              prixVente: a.prixVente,
              stockMinimum: a.stockMinimum,
              stockTotal: a.stockTotal,
              dateCreation: a.dateCreation,
              actif: a.actif,
              tauxTvaDefaut: a.tauxTvaDefaut,
              description: a.description,
              codeBarres: a.codeBarres,
              dernierPrixAchat: derniers[a.id],
            ))
        .toList();
  }

  @override
  Future<List<ArticleEntity>> getAllArticles() async {
    final articles = await db.articlesDao.getAllArticles();
    return _toEntities(articles);
  }

  @override
  Future<ArticleEntity?> getArticleById(int id) async {
    final a = await db.articlesDao.getArticleById(id);
    if (a == null) return null;
    return _toEntity(a);
  }

  @override
  Future<ArticleEntity?> getArticleByCode(String code) async {
    final a = await db.articlesDao.getArticleByCode(code);
    if (a == null) return null;
    return _toEntity(a);
  }

  @override
  Future<ArticleEntity?> trouverParScan(String saisie) async {
    final code = saisie.trim();
    final codeBarres = canoniserCodeBarres(code);
    if (codeBarres == null) return null;
    // Code-barres d'un lot (carton…) : l'article, dans ce lot.
    final lot = await db.customSelect(
      'SELECT * FROM article_conditionnements WHERE code_barres = ?',
      variables: [Variable.withString(codeBarres)],
    ).getSingleOrNull();
    if (lot != null) {
      final article =
          await db.articlesDao.getArticleById(lot.read<int>('article_id'));
      if (article != null && article.actif) {
        return (await _toEntity(article)).scanneDans(_lireConditionnement(lot));
      }
    }
    final a =
        await db.articlesDao.trouverParScan(codeBarres: codeBarres, code: code);
    if (a == null) return null;
    return _toEntity(a);
  }

  Conditionnement _lireConditionnement(QueryRow r) => Conditionnement(
        id: r.read<int>('id'),
        libelle: r.read<String>('libelle'),
        quantite: r.read<double>('quantite'),
        prixVente: r.read<double>('prix_vente'),
        codeBarres: r.readNullable<String>('code_barres'),
      );

  @override
  Future<ConditionnementsArticle> getConditionnements(int articleId) async {
    final unite = await db.customSelect(
      'SELECT unite, prix_vente FROM articles WHERE id = ?',
      variables: [Variable.withInt(articleId)],
    ).getSingleOrNull();
    final lots = await db.customSelect(
      'SELECT * FROM article_conditionnements WHERE article_id = ? '
      'ORDER BY quantite, position',
      variables: [Variable.withInt(articleId)],
    ).get();
    final u = unite?.readNullable<String>('unite')?.trim();
    return ConditionnementsArticle(
      unite: u == null || u.isEmpty ? uniteParDefaut : u,
      liste: lots.map(_lireConditionnement).toList(),
      prixUnite: unite?.readNullable<double>('prix_vente'),
    );
  }

  @override
  Future<void> enregistrerConditionnements(
      int articleId, ConditionnementsArticle conditionnements) async {
    final lots = [
      for (final c in conditionnements.liste)
        Conditionnement(
          libelle: c.libelle.trim(),
          quantite: c.quantite,
          prixVente: c.prixVente,
          codeBarres:
              c.codeBarres == null ? null : canoniserCodeBarres(c.codeBarres!),
        ),
    ];
    final codes = <String>{};
    for (final c in lots) {
      if (c.libelle.isEmpty) {
        throw Exception('Donnez un nom à chaque conditionnement.');
      }
      if (c.quantite <= 0) {
        throw Exception('« ${c.libelle} » doit contenir au moins une unité.');
      }
      final code = c.codeBarres;
      if (code == null) continue;
      if (!codes.add(code)) {
        throw Exception('Le code-barres $code est saisi deux fois.');
      }
      final article = await db.articlesDao.getArticleByCodeBarres(code);
      if (article != null) {
        throw CodeBarresDejaUtiliseException(code, article.nom);
      }
      final autre = await db.customSelect(
        'SELECT a.nom FROM article_conditionnements c '
        'JOIN articles a ON a.id = c.article_id '
        'WHERE c.code_barres = ? AND c.article_id <> ?',
        variables: [Variable.withString(code), Variable.withInt(articleId)],
      ).getSingleOrNull();
      if (autre != null) {
        throw CodeBarresDejaUtiliseException(code, autre.read<String>('nom'));
      }
    }
    await db.transaction(() async {
      await db.customStatement('UPDATE articles SET unite = ? WHERE id = ?',
          [conditionnements.unite.trim(), articleId]);
      await db.customStatement(
          'DELETE FROM article_conditionnements WHERE article_id = ?',
          [articleId]);
      for (var i = 0; i < lots.length; i++) {
        final c = lots[i];
        await db.customStatement(
          'INSERT INTO article_conditionnements '
          '(article_id, libelle, quantite, prix_vente, code_barres, position) '
          'VALUES (?, ?, ?, ?, ?, ?)',
          [articleId, c.libelle, c.quantite, c.prixVente, c.codeBarres, i],
        );
        // Un nom saisi librement rejoint le catalogue, pour être
        // proposé dans les autres fiches.
        await db.customStatement(
          'INSERT OR IGNORE INTO types_conditionnement (libelle) VALUES (?)',
          [c.libelle],
        );
      }
    });
  }

  /// Vérifie que [codeBarres] (canonique) n'est porté par aucun autre
  /// article que [articleId] — message clair plutôt qu'une erreur
  /// d'unicité SQLite brute.
  Future<void> _verifierCodeBarresLibre(String? codeBarres,
      {int? articleId}) async {
    if (codeBarres == null) return;
    final existant = await db.articlesDao.getArticleByCodeBarres(codeBarres);
    if (existant != null && existant.id != articleId) {
      throw CodeBarresDejaUtiliseException(codeBarres, existant.nom);
    }
    final lot = await db.customSelect(
      'SELECT a.nom FROM article_conditionnements c '
      'JOIN articles a ON a.id = c.article_id WHERE c.code_barres = ?',
      variables: [Variable.withString(codeBarres)],
    ).getSingleOrNull();
    if (lot != null) {
      throw CodeBarresDejaUtiliseException(codeBarres, lot.read<String>('nom'));
    }
  }

  @override
  Future<List<ArticleEntity>> searchArticles(String query) async {
    final articles = await db.articlesDao.searchArticles(query);
    return _toEntities(articles);
  }

  @override
  Future<List<ArticleEntity>> getLowStockArticles() async {
    final articles = await db.articlesDao.getLowStockArticles();
    return _toEntities(articles);
  }

  @override
  Future<int> createArticle({
    required String code,
    required String nom,
    int? categorieId,
    required double prixAchat,
    required double prixVente,
    required double stockMinimum,
    String? description,
    String? codeBarres,
  }) async {
    final codeBarresCanonique = canoniserCodeBarres(codeBarres);
    await _verifierCodeBarresLibre(codeBarresCanonique);
    return db.articlesDao.createArticle(ArticlesCompanion.insert(
      code: code,
      nom: nom,
      categorieId: Value(categorieId),
      prixAchat: Value(prixAchat),
      prixVente: prixVente,
      stockMinimum: Value(stockMinimum),
      description: Value(description),
      codeBarres: Value(codeBarresCanonique),
    ));
  }

  @override
  Future<void> updateArticle(ArticleEntity article) async {
    final codeBarresCanonique = canoniserCodeBarres(article.codeBarres);
    await _verifierCodeBarresLibre(codeBarresCanonique, articleId: article.id);
    await db.articlesDao.updateArticle(Article(
      id: article.id,
      code: article.code,
      nom: article.nom,
      categorieId: article.categorieId,
      prixAchat: article.prixAchat,
      prixVente: article.prixVente,
      stockMinimum: article.stockMinimum,
      stockTotal: article.stockTotal,
      dateCreation: article.dateCreation,
      actif: article.actif,
      tauxTvaDefaut: 18,
      description: article.description,
      codeBarres: codeBarresCanonique,
    ));
  }

  @override
  Future<String> genererProchainCodeArticle() =>
      db.articlesDao.genererProchainCode();

  @override
  Future<bool> estArticleUtilise(int id) =>
      db.articlesDao.estArticleUtilise(id);

  @override
  Future<SuppressionArticleResult> supprimerOuArchiverArticle(int id) async {
    final utilise = await db.articlesDao.estArticleUtilise(id);
    if (utilise) {
      // Archivage logique : l'article disparaît des listes et des
      // recherches mais reste dans tous les documents historiques.
      await db.articlesDao.deactivateArticle(id);
      return SuppressionArticleResult.archive;
    } else {
      // Aucun document ne référence cet article : suppression physique.
      await db.articlesDao.deleteArticleDefinitivement(id);
      return SuppressionArticleResult.supprime;
    }
  }

  @override
  @Deprecated('Utiliser supprimerOuArchiverArticle à la place')
  Future<void> deleteArticle(int id) async {
    await db.articlesDao.deactivateArticle(id);
  }

  @override
  Future<double> getStockInStore(int articleId, int storeId) =>
      db.articlesDao.getStockForArticleInStore(articleId, storeId);

  @override
  Future<void> adjustStock({
    required int articleId,
    required int storeId,
    required double delta,
  }) =>
      db.articlesDao
          .adjustStock(articleId: articleId, storeId: storeId, delta: delta);

  @override
  Future<List<ArticleEntity>> getArticlesRecents(int storeId,
      {int limit = 8}) async {
    final rows = await db.customSelect(
      '''
      SELECT dl.article_id AS article_id, MAX(cd.date_creation) AS derniere_vente
      FROM document_lines dl
      JOIN commercial_documents cd ON dl.document_id = cd.id
      WHERE cd.type = 'facture' AND cd.statut != 'annule' AND cd.store_id = ?
      GROUP BY dl.article_id
      ORDER BY derniere_vente DESC
      LIMIT ?
      ''',
      variables: [Variable.withInt(storeId), Variable.withInt(limit)],
    ).get();

    final articles = <ArticleEntity>[];
    for (final row in rows) {
      final article = await getArticleById(row.data['article_id'] as int);
      if (article != null && article.actif) articles.add(article);
    }
    return articles;
  }

  @override
  Future<List<CategoryEntity>> getAllCategories() async {
    final cats = await db.articlesDao.getAllCategories();
    return cats.map((c) => CategoryEntity(id: c.id, nom: c.nom)).toList();
  }

  @override
  Future<int> createCategory(String nom) =>
      db.articlesDao.createCategory(CategoriesCompanion.insert(nom: nom));

  @override
  Future<List<TypeConditionnement>> getTypesConditionnement() async {
    final rows = await db
        .customSelect(
          'SELECT id, libelle, quantite FROM types_conditionnement '
          'ORDER BY libelle COLLATE NOCASE',
        )
        .get();
    return [
      for (final r in rows)
        TypeConditionnement(
          id: r.read<int>('id'),
          libelle: r.read<String>('libelle'),
          quantite: r.readNullable<double>('quantite'),
        ),
    ];
  }

  @override
  Future<void> enregistrerTypeConditionnement(String libelle,
      {double? quantite, int? id}) async {
    final nom = libelle.trim();
    if (nom.isEmpty) {
      throw Exception('Donnez un nom au conditionnement.');
    }
    if (quantite != null && quantite <= 0) {
      throw Exception('La contenance doit être supérieure à 0.');
    }
    final doublon = await db.customSelect(
      'SELECT id FROM types_conditionnement '
      'WHERE libelle = ? COLLATE NOCASE AND id <> ?',
      variables: [Variable.withString(nom), Variable.withInt(id ?? -1)],
    ).getSingleOrNull();
    if (doublon != null) {
      throw Exception('Le conditionnement « $nom » existe déjà.');
    }
    if (id == null) {
      await db.customStatement(
          'INSERT INTO types_conditionnement (libelle, quantite) '
          'VALUES (?, ?)',
          [nom, quantite]);
    } else {
      await db.customStatement(
          'UPDATE types_conditionnement SET libelle = ?, quantite = ? '
          'WHERE id = ?',
          [nom, quantite, id]);
    }
  }

  @override
  Future<void> supprimerTypeConditionnement(int id) => db
      .customStatement('DELETE FROM types_conditionnement WHERE id = ?', [id]);
}

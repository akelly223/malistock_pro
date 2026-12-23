import 'dart:convert';
import 'dart:io';

import '../../domain/entities/article.dart';
import '../../domain/entities/conditionnement.dart';
import '../../domain/repositories/article_repository.dart';

/// Une ligne analysée depuis le fichier d'import.
class ArticleImportRow {
  final int lineNumber;
  final String code;
  final String famille;
  final String nom;
  final double prixAchat;
  final double prixVente;
  final double? stockInitial;

  /// Unité de base (colonne 7, ex. « Pièce »). Null = non renseignée.
  final String? unite;

  /// Lots vendus en gros (colonne 8, ex. `Carton:50:3250`).
  final List<Conditionnement> conditionnements;

  /// Colonne 8 illisible : l'article est importé sans ses lots et l'erreur
  /// est signalée dans le résumé.
  final String? erreurConditionnements;

  const ArticleImportRow({
    required this.lineNumber,
    required this.code,
    required this.famille,
    required this.nom,
    required this.prixAchat,
    required this.prixVente,
    this.stockInitial,
    this.unite,
    this.conditionnements = const [],
    this.erreurConditionnements,
  });

  /// Le fichier renseigne l'unité ou les lots de cet article.
  bool get aConditionnements => unite != null || conditionnements.isNotEmpty;
}

/// Résumé après un import.
class ArticleImportResult {
  final int importes;
  final int misAJour;
  final int ignores;
  final List<String> erreurs;

  const ArticleImportResult({
    required this.importes,
    required this.misAJour,
    required this.ignores,
    required this.erreurs,
  });
}

enum DoublonStrategie { ignorer, mettreAJour, demanderChaque }

class ArticleImportService {
  final ArticleRepository _repo;

  const ArticleImportService(this._repo);

  /// Lit un fichier TXT/CSV en essayant UTF-8 puis Latin-1 (Windows-1252).
  static Future<String> lireFichier(String filePath) async {
    final file = File(filePath);
    try {
      return await file.readAsString(encoding: utf8);
    } catch (_) {
      return await file.readAsString(encoding: latin1);
    }
  }

  /// Analyse le contenu d'un fichier TXT ou CSV.
  ///
  /// Format attendu (Sage Gestion Commerciale) :
  ///   CodeArticle [tab] Famille [tab] Désignation [tab] PrixAchat [tab] PrixVente
  ///
  /// Également accepté :
  ///   - Séparateur point-virgule (CSV)
  ///   - 4 colonnes sans famille : CodeArticle | Désignation | PrixAchat | PrixVente
  ///   - 6 colonnes avec stock  : CodeArticle | Famille | Désignation | PrixAchat | PrixVente | Stock
  ///   - 7 et 8 colonnes : … | Stock | Unité | Conditionnements, où
  ///     Conditionnements = `Libellé:Contient:Prix[:CodeBarres]` séparés
  ///     par `|` (ex. `Demi-carton:25:1700|Carton:50:3250:6111234567890`).
  ///     Le stock peut alors rester vide.
  static List<ArticleImportRow> parseContent(String content) {
    final rows = <ArticleImportRow>[];
    final lines = content.split(RegExp(r'\r?\n'));

    for (int i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;

      final cols = _splitLine(line);
      if (cols.length < 4) continue;

      String code, famille, nom;
      double? prixAchat, prixVente;
      double? stockInitial;
      String? unite;
      var conditionnements = const <Conditionnement>[];
      String? erreurConditionnements;

      if (cols.length >= 5) {
        code = cols[0].trim();
        famille = cols[1].trim();
        nom = cols[2].trim();
        prixAchat = _parsePrice(cols[3]);
        prixVente = _parsePrice(cols[4]);
        if (cols.length >= 6) stockInitial = _parsePrice(cols[5]);
        if (cols.length >= 7 && cols[6].trim().isNotEmpty) {
          unite = cols[6].trim();
        }
        if (cols.length >= 8) {
          try {
            conditionnements = parseConditionnements(cols[7]);
          } on FormatException catch (e) {
            erreurConditionnements = e.message;
          }
        }
      } else {
        // 4 colonnes : code | désignation | PA | PV
        code = cols[0].trim();
        famille = '';
        nom = cols[1].trim();
        prixAchat = _parsePrice(cols[2]);
        prixVente = _parsePrice(cols[3]);
      }

      if (code.isEmpty || nom.isEmpty) continue;
      if (prixAchat == null || prixVente == null) continue;

      rows.add(ArticleImportRow(
        lineNumber: i + 1,
        code: code,
        famille: famille,
        nom: nom,
        prixAchat: prixAchat,
        prixVente: prixVente,
        stockInitial: stockInitial,
        unite: unite,
        conditionnements: conditionnements,
        erreurConditionnements: erreurConditionnements,
      ));
    }

    return rows;
  }

  /// `Demi-carton:25:1700|Carton:50:3250:6111234567890` → lots.
  /// Lance [FormatException] avec un message lisible si un lot est mal
  /// écrit (nom vide, quantité ou prix absent ou nul).
  static List<Conditionnement> parseConditionnements(String texte) {
    final lots = <Conditionnement>[];
    for (final brut in texte.split('|')) {
      final lot = brut.trim();
      if (lot.isEmpty) continue;
      final p = lot.split(':').map((s) => s.trim()).toList();
      final quantite = p.length >= 2 ? _parsePrice(p[1]) : null;
      final prix = p.length >= 3 ? _parsePrice(p[2]) : null;
      if (p.length < 3 ||
          p.length > 4 ||
          p[0].isEmpty ||
          quantite == null ||
          quantite <= 0 ||
          prix == null ||
          prix <= 0) {
        throw FormatException('conditionnement « $lot » illisible '
            '(attendu Libellé:Contient:Prix, ex. Carton:50:3250)');
      }
      lots.add(Conditionnement(
        libelle: p[0],
        quantite: quantite,
        prixVente: prix,
        codeBarres: p.length == 4 && p[3].isNotEmpty ? p[3] : null,
      ));
    }
    return lots;
  }

  static List<String> _splitLine(String line) {
    if (line.contains('\t')) return line.split('\t');
    if (line.contains(';')) return line.split(';');
    return line.split(',');
  }

  /// Convertit une valeur prix Sage ("7000,000000" ou "7000.000000") en double.
  static double? _parsePrice(String s) {
    final cleaned = s.trim().replaceAll(' ', '').replaceAll(',', '.');
    return double.tryParse(cleaned);
  }

  /// Retourne les codes qui correspondent à des articles déjà en base.
  Future<Set<String>> trouverDoublons(List<ArticleImportRow> rows) async {
    final doublons = <String>{};
    for (final row in rows) {
      final existant = await _repo.getArticleByCode(row.code);
      if (existant != null) doublons.add(row.code);
    }
    return doublons;
  }

  Future<ArticleImportResult> importerArticles({
    required List<ArticleImportRow> rows,
    required DoublonStrategie doublonStrategie,
    required bool importerStock,
    int? storeId,
    Map<String, DoublonStrategie>? strategieParArticle,
    void Function(int done, int total)? onProgress,
  }) async {
    int importes = 0;
    int misAJour = 0;
    int ignores = 0;
    final erreurs = <String>[];

    // Famille du fichier → catégorie, retrouvée par son nom (sans tenir
    // compte des majuscules) ou créée à la première rencontre.
    final categories = {
      for (final c in await _repo.getAllCategories())
        c.nom.trim().toLowerCase(): c.id,
    };
    Future<int?> categorie(String famille) async {
      final nom = famille.trim();
      if (nom.isEmpty) return null;
      final cle = nom.toLowerCase();
      return categories[cle] ??= await _repo.createCategory(nom);
    }

    for (int i = 0; i < rows.length; i++) {
      final row = rows[i];

      if (i % 5 == 0 || i == rows.length - 1) {
        onProgress?.call(i, rows.length);
      }

      try {
        final existant = await _repo.getArticleByCode(row.code);
        int? articleId;

        if (existant == null) {
          final id = await _repo.createArticle(
            code: row.code,
            nom: row.nom,
            categorieId: await categorie(row.famille),
            prixAchat: row.prixAchat,
            prixVente: row.prixVente,
            stockMinimum: 0,
          );
          articleId = id;
          if (importerStock &&
              storeId != null &&
              row.stockInitial != null &&
              row.stockInitial! > 0) {
            await _repo.adjustStock(
              articleId: id,
              storeId: storeId,
              delta: row.stockInitial!,
            );
          }
          importes++;
        } else {
          final strategie = strategieParArticle?[row.code] ?? doublonStrategie;

          if (strategie == DoublonStrategie.mettreAJour) {
            // copyWith : code-barres, description, TVA… de l'article sont
            // conservés (seuls nom, prix et famille viennent du fichier).
            await _repo.updateArticle(existant.copyWith(
              nom: row.nom,
              prixAchat: row.prixAchat,
              prixVente: row.prixVente,
              categorieId: await categorie(row.famille),
            ));
            articleId = existant.id;
            misAJour++;
          } else {
            ignores++;
          }
        }
        if (articleId != null) {
          await _importerConditionnements(articleId, row, erreurs);
        }
      } catch (e) {
        erreurs.add('Ligne ${row.lineNumber} (${row.code}) : ${e.toString()}');
      }
    }

    onProgress?.call(rows.length, rows.length);

    return ArticleImportResult(
      importes: importes,
      misAJour: misAJour,
      ignores: ignores,
      erreurs: erreurs,
    );
  }

  /// Unité et lots du fichier pour l'article [articleId]. L'article est déjà
  /// importé : un lot refusé (code-barres en double…) est seulement signalé.
  /// Colonne des lots vide = lots existants conservés (seule l'unité change).
  Future<void> _importerConditionnements(
      int articleId, ArticleImportRow row, List<String> erreurs) async {
    final prefixe = 'Ligne ${row.lineNumber} (${row.code}) : article importé';
    if (row.erreurConditionnements != null) {
      erreurs.add('$prefixe sans ses conditionnements, '
          '${row.erreurConditionnements}');
    }
    if (!row.aConditionnements) return;
    try {
      final actuels = await _repo.getConditionnements(articleId);
      await _repo.enregistrerConditionnements(
        articleId,
        ConditionnementsArticle(
          unite: row.unite ?? actuels.unite,
          liste: row.conditionnements.isNotEmpty
              ? row.conditionnements
              : actuels.liste,
        ),
      );
    } catch (e) {
      erreurs.add('$prefixe, mais conditionnements refusés : '
          '${e.toString().replaceFirst('Exception: ', '')}');
    }
  }
}

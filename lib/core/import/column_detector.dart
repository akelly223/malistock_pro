import 'import_field.dart';

/// Détecte automatiquement la correspondance entre les colonnes
/// d'un fichier et les champs cibles, par correspondance floue.
abstract final class ColumnDetector {
  /// Retourne un mapping `index colonne → ImportField` pour les colonnes
  /// dont la correspondance a été trouvée automatiquement.
  ///
  /// Un champ ne peut être assigné qu'à une seule colonne (la première
  /// correspondance trouvée). Les colonnes sans correspondance ont `null`.
  static Map<int, ImportField?> detect(
    List<String> headers,
    List<ImportField> availableFields,
  ) {
    final mappings = <int, ImportField?>{};
    final alreadyMapped = <ImportField>{};

    for (int i = 0; i < headers.length; i++) {
      final normalized = normalizeForDetection(headers[i]);
      if (normalized.isEmpty) {
        mappings[i] = null;
        continue;
      }

      ImportField? best;
      for (final field in availableFields) {
        if (alreadyMapped.contains(field)) continue;
        final meta = importFieldMeta[field]!;
        if (meta.aliases.any((alias) => alias == normalized)) {
          best = field;
          break;
        }
      }

      // Deuxième passe : correspondance partielle (contient l'alias)
      if (best == null) {
        for (final field in availableFields) {
          if (alreadyMapped.contains(field)) continue;
          final meta = importFieldMeta[field]!;
          if (meta.aliases
              .any((a) => normalized.contains(a) || a.contains(normalized))) {
            best = field;
            break;
          }
        }
      }

      mappings[i] = best;
      if (best != null) alreadyMapped.add(best);
    }

    return mappings;
  }

  /// Variante pour un fichier sans ligne de titres : reconnaît le nom et
  /// le téléphone d'après le contenu des colonnes. Les autres colonnes
  /// restent à associer à la main.
  static Map<int, ImportField?> detectSansEntete(
    List<List<String>> rows,
    List<ImportField> availableFields,
  ) {
    final nbColonnes = rows.isEmpty ? 0 : rows.first.length;
    final mappings = <int, ImportField?>{
      for (int i = 0; i < nbColonnes; i++) i: null,
    };

    final valeurs = [
      for (int i = 0; i < nbColonnes; i++)
        rows.map((r) => r[i].trim()).where((v) => v.isNotEmpty).toList(),
    ];

    final champTexte = availableFields.contains(ImportField.nom)
        ? ImportField.nom
        : availableFields.contains(ImportField.designation)
            ? ImportField.designation
            : null;
    final colonneTexte = _colonneTexte(valeurs, rows.length);
    if (champTexte != null && colonneTexte != null) {
      mappings[colonneTexte] = champTexte;
    }

    if (availableFields.contains(ImportField.telephone)) {
      for (int i = 0; i < nbColonnes; i++) {
        if (mappings[i] == null && _estColonneTelephone(valeurs[i])) {
          mappings[i] = ImportField.telephone;
          break;
        }
      }
    }

    return mappings;
  }

  /// La colonne de texte aux valeurs les plus variées, puis les plus
  /// longues : le nom complet plutôt que le code, un pays répété ou une
  /// version abrégée du nom. À égalité, la première colonne gagne.
  static int? _colonneTexte(List<List<String>> valeurs, int nbLignes) {
    int? meilleure;
    var meilleurDistinct = 1;
    var meilleureLongueur = 0.0;

    for (int i = 0; i < valeurs.length; i++) {
      final v = valeurs[i];
      final texte = v.where((c) => c.contains(RegExp(r'[^\W\d_]'))).length;
      if (texte * 2 < nbLignes) continue;

      final distinct = v.toSet().length;
      final longueur = v.fold<int>(0, (s, c) => s + c.length) / v.length;
      if (distinct > meilleurDistinct ||
          (distinct == meilleurDistinct && longueur > meilleureLongueur)) {
        meilleure = i;
        meilleurDistinct = distinct;
        meilleureLongueur = longueur;
      }
    }
    return meilleure;
  }

  static bool _estColonneTelephone(List<String> valeurs) {
    if (valeurs.toSet().length < 2) return false;
    final format = RegExp(r'^\+?[\d\s.\-]{8,}$');
    return valeurs.every(format.hasMatch);
  }
}

/// Résultat du parsing d'un fichier (avant le mapping des colonnes).
class ParsedFile {
  final String fileName;
  final List<String> headers;

  /// Lignes de données (sans l'en-tête). Chaque ligne est une liste de valeurs brutes.
  final List<List<String>> rows;

  /// Vrai si le fichier n'a pas de ligne de titres : [headers] contient
  /// alors des noms génériques (« Colonne 1 »…) et les colonnes sont
  /// reconnues d'après leur contenu.
  final bool sansEntete;

  const ParsedFile({
    required this.fileName,
    required this.headers,
    required this.rows,
    this.sansEntete = false,
  });

  int get totalRows => rows.length;
}

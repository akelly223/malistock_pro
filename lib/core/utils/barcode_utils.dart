/// Utilitaires code-barres / ISBN pour la saisie à la douchette.
///
/// Une douchette USB se comporte comme un clavier : elle tape le code puis
/// Entrée. Les codes sont toujours stockés et recherchés sous leur forme
/// canonique (voir [canoniserCodeBarres]) pour qu'un même livre soit
/// retrouvé qu'il ait été saisi « 978-2-07-061275-8 », « 2070612759 »
/// (ISBN-10) ou scanné « 9782070612758 » (EAN-13 imprimé au dos).
library;

/// Retire espaces, tirets et points ; met le `x` final d'un ISBN-10 en
/// majuscule. Une cellule Excel numérique lue « 9782070612758.0 » perd
/// d'abord sa partie décimale nulle. Retourne une chaîne vide si rien
/// d'utile n'a été saisi.
String normaliserCodeBarres(String saisie) => saisie
    .trim()
    .replaceFirstMapped(RegExp(r'^(\d+)\.0+$'), (m) => m[1]!)
    .replaceAll(RegExp(r'[\s\-.]'), '')
    .toUpperCase();

/// Forme canonique stockée en base : normalisée, et un ISBN-10 valide est
/// converti en ISBN-13 (c'est ce que la douchette lit sur le livre).
/// Retourne null si la saisie est vide.
String? canoniserCodeBarres(String? saisie) {
  if (saisie == null) return null;
  final code = normaliserCodeBarres(saisie);
  if (code.isEmpty) return null;
  return isbn10VersIsbn13(code) ?? code;
}

/// Convertit un ISBN-10 valide (clé de contrôle comprise) en ISBN-13
/// préfixé 978. Retourne null si [code] n'est pas un ISBN-10 valide.
String? isbn10VersIsbn13(String code) {
  if (!RegExp(r'^\d{9}[\dX]$').hasMatch(code)) return null;
  var somme = 0;
  for (var i = 0; i < 10; i++) {
    final c = code[i];
    final v = c == 'X' ? 10 : int.parse(c);
    somme += v * (10 - i);
  }
  if (somme % 11 != 0) return null;
  final base = '978${code.substring(0, 9)}';
  return '$base${_cleEan13(base)}';
}

/// Vrai si [code] ressemble à un code-barres produit (EAN-8, UPC-A,
/// EAN-13/ISBN-13, ISBN-10) plutôt qu'à une recherche texte : sert à
/// décider s'il faut proposer de créer l'article quand le scan ne trouve
/// rien.
bool estCodeBarresProbable(String saisie) {
  final code = normaliserCodeBarres(saisie);
  return RegExp(r'^\d{8,14}$').hasMatch(code) ||
      RegExp(r'^\d{9}X$').hasMatch(code);
}

/// Clé de contrôle EAN-13 pour les 12 premiers chiffres.
int _cleEan13(String douzeChiffres) {
  var somme = 0;
  for (var i = 0; i < 12; i++) {
    final v = int.parse(douzeChiffres[i]);
    somme += i.isEven ? v : v * 3;
  }
  return (10 - somme % 10) % 10;
}

/// Outils de recherche tolérante : majuscules, accents, ponctuation et
/// ordre des mots ignorés ; un morceau de mot suffit.
library;

const _variantes = {
  'a': 'àâäáãå',
  'c': 'ç',
  'e': 'éèêë',
  'i': 'îïíì',
  'n': 'ñ',
  'o': 'ôöóòõ',
  'u': 'ùûüú',
  'y': 'ÿý',
};

final _sansAccent = {
  for (final e in _variantes.entries)
    for (final lettre in e.value.split('')) lettre: e.key,
};

final _separateurs = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// Minuscules, sans accents, ponctuation remplacée par une espace.
String normaliserTexte(String texte) => texte
    .toLowerCase()
    .split('')
    .map((c) => _sansAccent[c] ?? c)
    .join()
    .replaceAll(_separateurs, ' ')
    .trim();

/// Mots de la recherche : « Blo_Cube réch » → [blo, cube, rech].
List<String> motsRecherche(String saisie) =>
    normaliserTexte(saisie).split(' ').where((m) => m.isNotEmpty).toList();

/// Motif SQLite GLOB « contient [mot] » insensible à la casse et aux
/// accents (LIKE distingue « é » de « e » et de « É »). [mot] doit être
/// issu de [motsRecherche] : il ne contient aucun caractère spécial.
String motifGlobContient(String mot) {
  final motif = StringBuffer('*');
  for (final c in mot.split('')) {
    final toutes = '$c${_variantes[c] ?? ''}';
    final classe = {...toutes.split(''), ...toutes.toUpperCase().split('')};
    motif.write(classe.length == 1 ? c : '[${classe.join()}]');
  }
  motif.write('*');
  return motif.toString();
}

/// Pertinence d'un article trouvé (plus petit = plus pertinent) : code
/// exact, puis nom qui commence par la saisie, code qui commence par la
/// saisie, mots qui commencent par la saisie, et enfin le reste.
int rangPertinence({
  required List<String> mots,
  required String nom,
  required String code,
  String? codeBarres,
}) {
  final phrase = mots.join(' ');
  final colle = mots.join();
  final nomNormalise = normaliserTexte(nom);
  final codeColle = normaliserTexte(code).replaceAll(' ', '');
  if (codeColle == colle || codeBarres?.toLowerCase() == colle) return 0;
  if (nomNormalise.startsWith(phrase)) return 1;
  if (codeColle.startsWith(colle)) return 2;
  final motsNom = nomNormalise.split(' ');
  if (mots.every((m) => motsNom.any((n) => n.startsWith(m)))) return 3;
  return 4;
}

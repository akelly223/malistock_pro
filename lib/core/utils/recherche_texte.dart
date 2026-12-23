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

/// Recherche d'un tiers (client, fournisseur) comme dans Sage : la saisie
/// peut être le début du nom, le début d'un mot, un morceau du nom, les
/// initiales ou des débuts de mots collés (« abs », « amab » ou « am sy »
/// trouvent « Amadou B Sylla »), ou une partie du téléphone.
///
/// Retourne le rang de pertinence (plus petit = plus pertinent) ou null
/// si le tiers ne correspond pas.
int? rangTiers(String saisie, {required String nom, String? telephone}) {
  final mots = motsRecherche(saisie);
  if (mots.isEmpty) return 0;
  final phrase = mots.join(' ');
  final colle = mots.join();
  final nomNormalise = normaliserTexte(nom);
  final motsNom = nomNormalise.split(' ').where((m) => m.isNotEmpty).toList();

  if (nomNormalise.startsWith(phrase)) return 0;
  if (motsNom.any((m) => m.startsWith(phrase))) return 1;
  if (_debutsDeMots(colle, motsNom)) return 2;
  if (mots.every((m) => motsNom.any((n) => n.startsWith(m)))) return 3;
  if (nomNormalise.contains(phrase) ||
      nomNormalise.replaceAll(' ', '').contains(colle)) {
    return 4;
  }
  final chiffres = colle.replaceAll(RegExp(r'[^0-9]'), '');
  if (chiffres.length >= 3 && chiffres.length == colle.length) {
    final tel = (telephone ?? '').replaceAll(RegExp(r'[^0-9]'), '');
    if (tel.contains(chiffres)) return 5;
  }
  return null;
}

/// Vrai si [saisie] se découpe en débuts de mots de [mots], pris dans
/// l'ordre (des mots peuvent être sautés) : « abs » = A(madou) B S(ylla).
bool _debutsDeMots(String saisie, List<String> mots,
    [int position = 0, int premierMot = 0]) {
  if (position == saisie.length) return true;
  for (var j = premierMot; j < mots.length; j++) {
    final mot = mots[j];
    final max = (saisie.length - position).clamp(0, mot.length);
    for (var k = max; k >= 1; k--) {
      if (mot.startsWith(saisie.substring(position, position + k)) &&
          _debutsDeMots(saisie, mots, position + k, j + 1)) {
        return true;
      }
    }
  }
  return false;
}

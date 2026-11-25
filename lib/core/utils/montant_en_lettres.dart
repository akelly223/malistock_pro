/// Conversion d'un montant en toutes lettres (français), pour la
/// mention « Arrêtée la présente facture à la somme de ... » imprimée
/// en bas des factures. Le franc CFA n'a pas de centimes : le montant
/// est arrondi à l'unité.
///
/// Règles appliquées : « vingt et un », « soixante et onze »,
/// « quatre-vingts » / « deux cents » (s seulement en fin de nombre),
/// « mille » invariable, « un million », « deux millions ».
class MontantEnLettres {
  MontantEnLettres._();

  static const _unites = [
    'zéro', 'un', 'deux', 'trois', 'quatre', 'cinq', 'six', 'sept',
    'huit', 'neuf', 'dix', 'onze', 'douze', 'treize', 'quatorze',
    'quinze', 'seize', 'dix-sept', 'dix-huit', 'dix-neuf',
  ];

  static const _dizaines = [
    '', '', 'vingt', 'trente', 'quarante', 'cinquante', 'soixante',
  ];

  /// Ex: 125000 → « cent vingt-cinq mille ».
  static String nombre(int n) {
    if (n < 0) return 'moins ${nombre(-n)}';
    if (n == 0) return 'zéro';
    final parties = <String>[];
    const echelles = [
      (1000000000, 'milliard'),
      (1000000, 'million'),
    ];
    var reste = n;
    for (final (valeur, nom) in echelles) {
      final q = reste ~/ valeur;
      if (q > 0) {
        parties.add('${_moinsDeMille(q, finale: true)} $nom${q > 1 ? 's' : ''}');
        reste %= valeur;
      }
    }
    final milliers = reste ~/ 1000;
    if (milliers > 0) {
      // « mille » et non « un mille » ; « deux cent mille » (pas de s).
      parties.add(milliers == 1
          ? 'mille'
          : '${_moinsDeMille(milliers, finale: false)} mille');
      reste %= 1000;
    }
    if (reste > 0) parties.add(_moinsDeMille(reste, finale: true));
    return parties.join(' ');
  }

  /// Ex: 125000 → « Cent vingt-cinq mille francs CFA ».
  static String francsCfa(double montant) {
    final n = montant.round();
    final texte = '${nombre(n)} franc${n.abs() > 1 ? 's' : ''} CFA';
    return texte[0].toUpperCase() + texte.substring(1);
  }

  /// [finale] : le nombre termine l'expression (accord de « cents » et
  /// « quatre-vingts »).
  static String _moinsDeMille(int n, {required bool finale}) {
    final centaines = n ~/ 100;
    final reste = n % 100;
    final parties = <String>[];
    if (centaines > 0) {
      final pluriel = centaines > 1 && reste == 0 && finale;
      parties.add(centaines == 1
          ? 'cent'
          : '${_unites[centaines]} cent${pluriel ? 's' : ''}');
    }
    if (reste > 0) parties.add(_moinsDeCent(reste, finale: finale));
    return parties.join(' ');
  }

  static String _moinsDeCent(int n, {required bool finale}) {
    if (n < 20) return _unites[n];
    final d = n ~/ 10;
    final u = n % 10;
    if (d == 7 || d == 9) {
      // 70-79 : soixante-dix... ; 90-99 : quatre-vingt-dix...
      if (d == 7 && u == 1) return 'soixante et onze';
      final base = d == 7 ? 'soixante' : 'quatre-vingt';
      return '$base-${_unites[10 + u]}';
    }
    if (d == 8) {
      if (u == 0) return finale ? 'quatre-vingts' : 'quatre-vingt';
      return 'quatre-vingt-${_unites[u]}';
    }
    if (u == 0) return _dizaines[d];
    if (u == 1) return '${_dizaines[d]} et un';
    return '${_dizaines[d]}-${_unites[u]}';
  }
}

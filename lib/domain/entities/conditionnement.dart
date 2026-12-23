/// Vente au détail et en gros (conditionnements, comme Sage).
///
/// Le stock d'un article est toujours compté dans son unité de base
/// (Pièce, Ramette, Boîte…). Un conditionnement est un lot de cette unité
/// vendu à son propre prix : « Carton » de 50 pièces à 3 250 F.
library;

/// Unité de base proposée quand l'article n'en précise pas.
const uniteParDefaut = 'Pièce';

/// Unités de base suggérées dans la fiche article (saisie libre possible).
const unitesSuggerees = [
  'Pièce',
  'Ramette',
  'Boîte',
  'Paquet',
  'Plaquette',
  'Rouleau',
  'Mètre',
  'Kg',
  'Litre',
];

/// Conditionnements suggérés dans la fiche article (saisie libre possible).
const conditionnementsSuggeres = [
  'Carton',
  'Demi-carton',
  'Paquet',
  'Boîte',
  'Douzaine',
  'Lot',
  'Ballot',
  'Sac',
];

/// Conditionnement du catalogue de la boutique (Carton, Ballot de 25…),
/// créé une fois puis proposé dans toutes les fiches articles.
class TypeConditionnement {
  final int id;
  final String libelle;

  /// Contenance habituelle (en unités de base), pré-remplie dans la
  /// fiche article ; null quand elle varie d'un article à l'autre.
  final double? quantite;

  const TypeConditionnement({
    required this.id,
    required this.libelle,
    this.quantite,
  });
}

class Conditionnement {
  final int? id;

  /// Nom du lot : « Carton », « Demi-carton »…
  final String libelle;

  /// Nombre d'unités de base dans le lot (50 pièces par carton).
  final double quantite;

  /// Prix de vente du lot entier.
  final double prixVente;

  /// Code-barres du lot (souvent différent de celui de l'unité).
  final String? codeBarres;

  const Conditionnement({
    this.id,
    required this.libelle,
    required this.quantite,
    required this.prixVente,
    this.codeBarres,
  });

  /// Prix revenant à une unité de base (3 250 / 50 = 65 F).
  double get prixUnitaire => quantite > 0 ? prixVente / quantite : 0;

  /// « Carton (50) ».
  String get libelleComplet => '$libelle (${formaterQuantite(quantite)})';
}

/// Unité de base et conditionnements d'un article.
class ConditionnementsArticle {
  final String unite;
  final List<Conditionnement> liste;

  /// Prix de vente d'une unité de base (prix de l'article au détail).
  final double? prixUnite;

  const ConditionnementsArticle({
    this.unite = uniteParDefaut,
    this.liste = const [],
    this.prixUnite,
  });

  static const vide = ConditionnementsArticle();

  /// Conditionnement dont le lot contient [facteur] unités, s'il existe.
  Conditionnement? pourFacteur(double facteur, {String? libelle}) {
    for (final c in liste) {
      if ((c.quantite - facteur).abs() < 1e-9 &&
          (libelle == null || c.libelle == libelle)) {
        return c;
      }
    }
    return null;
  }

  /// Stock exprimé avec le plus grand conditionnement : 130 pièces avec
  /// un carton de 50 → « 2 Carton + 30 Pièce ». Sans conditionnement :
  /// « 130 Pièce ».
  String decrireStock(double stock) {
    final base = '${formaterQuantite(stock)} $unite';
    if (liste.isEmpty || stock <= 0) return base;
    final plusGrand = liste.reduce((a, b) => a.quantite >= b.quantite ? a : b);
    final lots = (stock / plusGrand.quantite).floorToDouble();
    if (lots < 1) return base;
    final reste = stock - lots * plusGrand.quantite;
    return reste > 1e-9
        ? '${formaterQuantite(lots)} ${plusGrand.libelle} + '
            '${formaterQuantite(reste)} $unite'
        : '${formaterQuantite(lots)} ${plusGrand.libelle}';
  }
}

/// 2 → « 2 », 2.5 → « 2.5 », 0.333… → « 0.33 ».
String formaterQuantite(double q) {
  if ((q - q.roundToDouble()).abs() < 1e-9) return q.round().toString();
  return q
      .toStringAsFixed(2)
      .replaceAll(RegExp(r'0+$'), '')
      .replaceAll(RegExp(r'\.$'), '');
}

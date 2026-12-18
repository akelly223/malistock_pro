import '../../core/constants/db_constants.dart';

enum TypeMouvementCaisse {
  vente('vente', 'Vente'),
  encaissement('encaissement', 'Règlement de dette'),
  remboursement('remboursement', 'Trop-perçu rendu'),
  annulation('annulation', 'Vente annulée'),
  entree('entree', 'Entrée d\'argent'),
  sortie('sortie', 'Sortie d\'argent');

  final String code;
  final String libelle;
  const TypeMouvementCaisse(this.code, this.libelle);

  static TypeMouvementCaisse fromCode(String code) =>
      values.firstWhere((t) => t.code == code, orElse: () => entree);
}

const libellesModesPaiement = {
  DbConstants.paymentEspeces: 'Espèces',
  DbConstants.paymentOrangeMoney: 'Orange Money',
  DbConstants.paymentMoovMoney: 'Moov Money',
  DbConstants.paymentVirement: 'Virement',
  DbConstants.paymentCheque: 'Chèque',
};

class CaisseMouvementEntity {
  final DateTime date;
  final TypeMouvementCaisse type;
  final String? documentNumero;
  final String modePaiement;
  final double montant;
  final String? libelle;

  const CaisseMouvementEntity({
    required this.date,
    required this.type,
    required this.modePaiement,
    required this.montant,
    this.documentNumero,
    this.libelle,
  });
}

class CaisseSessionEntity {
  final int id;
  final int userId;
  final String userNom;
  final double fondInitial;
  final DateTime dateOuverture;
  final DateTime? dateCloture;
  final double? especesComptees;
  final double? _attenduesFigees;
  final String? note;

  /// Du plus récent au plus ancien.
  final List<CaisseMouvementEntity> mouvements;

  const CaisseSessionEntity({
    required this.id,
    required this.userId,
    required this.userNom,
    required this.fondInitial,
    required this.dateOuverture,
    required this.mouvements,
    this.dateCloture,
    this.especesComptees,
    double? especesAttendues,
    this.note,
  }) : _attenduesFigees = especesAttendues;

  bool get estOuverte => dateCloture == null;

  /// Total encaissé par mode de paiement, sans le fond de caisse.
  Map<String, double> get totauxParMode {
    final totaux = <String, double>{};
    for (final m in mouvements) {
      totaux[m.modePaiement] = (totaux[m.modePaiement] ?? 0) + m.montant;
    }
    return totaux;
  }

  /// Espèces qui doivent se trouver dans la caisse.
  double get especesAttendues =>
      _attenduesFigees ??
      fondInitial + (totauxParMode[DbConstants.paymentEspeces] ?? 0);

  /// Positif : trop d'argent ; négatif : il en manque.
  double? get ecart =>
      especesComptees == null ? null : especesComptees! - especesAttendues;
}

/// Un poste vendeur ne peut pas encaisser sans caisse ouverte.
class CaisseFermeeException implements Exception {
  const CaisseFermeeException();
  @override
  String toString() =>
      'Votre caisse est fermée. Ouvrez-la (menu Caisse) avant d\'encaisser.';
}

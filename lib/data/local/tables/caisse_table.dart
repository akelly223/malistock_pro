import 'package:drift/drift.dart';
import 'users_table.dart';

/// Une caisse ouverte par un vendeur : du fond de départ au comptage de
/// fin de journée. Une seule caisse ouverte à la fois par vendeur
/// (index `ux_caisse_sessions_ouverte`). Ajout v26.
class CaisseSessions extends Table {
  IntColumn get id => integer().autoIncrement()();

  IntColumn get userId => integer().references(Users, #id)();

  /// Figé : reste lisible même si le compte est renommé.
  TextColumn get userNom => text()();

  RealColumn get fondInitial => real().withDefault(const Constant(0))();

  DateTimeColumn get dateOuverture => dateTime()();

  /// Null tant que la caisse est ouverte.
  DateTimeColumn get dateCloture => dateTime().nullable()();

  /// Espèces qui devaient se trouver dans la caisse à la clôture.
  RealColumn get especesAttendues => real().nullable()();

  /// Espèces réellement comptées.
  RealColumn get especesComptees => real().nullable()();

  TextColumn get note => text().nullable()();
}

/// Chaque entrée (montant positif) ou sortie (négatif) d'argent d'une
/// caisse, écrite dans la même transaction que la vente concernée.
class CaisseMouvements extends Table {
  IntColumn get id => integer().autoIncrement()();

  IntColumn get sessionId => integer().references(CaisseSessions, #id)();

  DateTimeColumn get dateMouvement => dateTime()();

  /// Code de `TypeMouvementCaisse`.
  TextColumn get type => text()();

  TextColumn get documentNumero => text().nullable()();

  TextColumn get modePaiement => text()();

  RealColumn get montant => real()();

  TextColumn get libelle => text().nullable()();
}

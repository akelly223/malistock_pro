import 'package:drift/drift.dart';
import 'users_table.dart';

/// Dépenses de l'entreprise (électricité, loyer, maintenance, salaires...).
/// Elles ne touchent ni le stock ni les ventes : elles servent à suivre
/// ce que coûte le fonctionnement du commerce et à calculer le bénéfice
/// net du tableau de bord. Ajout v24.
class Expenses extends Table {
  IntColumn get id => integer().autoIncrement()();

  DateTimeColumn get dateDepense => dateTime()();

  /// Code de [CategorieDepense] (ex: 'electricite', 'maintenance').
  TextColumn get categorie => text()();

  /// Ex: « Facture EDM novembre », « Réparation climatiseur ».
  TextColumn get libelle => text().withLength(min: 1, max: 200)();

  RealColumn get montant => real()();

  TextColumn get modePaiement => text().withDefault(const Constant('especes'))();

  /// À qui on a payé (EDM, technicien, propriétaire...). Facultatif.
  TextColumn get beneficiaire => text().nullable()();

  TextColumn get notes => text().nullable()();

  IntColumn get createdById => integer().nullable().references(Users, #id)();

  DateTimeColumn get dateCreation =>
      dateTime().withDefault(currentDateAndTime)();
}

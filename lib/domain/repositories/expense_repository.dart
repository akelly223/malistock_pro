import '../entities/expense.dart';

abstract class ExpenseRepository {
  /// Dépenses dont la date est dans [debut, fin[, plus récentes d'abord.
  /// Bornes nulles : pas de limite.
  Future<List<ExpenseEntity>> getDepenses({DateTime? debut, DateTime? fin});

  /// Crée la dépense si `id` est null, sinon la met à jour. Retourne l'id.
  Future<int> enregistrer(ExpenseEntity depense);

  Future<void> supprimer(int id);

  /// Total des dépenses dans [debut, fin[.
  Future<double> totalSurPeriode(DateTime debut, DateTime fin);
}

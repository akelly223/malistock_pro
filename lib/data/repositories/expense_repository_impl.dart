import 'package:drift/drift.dart';
import '../local/database.dart';
import '../../domain/entities/expense.dart';
import '../../domain/repositories/expense_repository.dart';

class ExpenseRepositoryImpl implements ExpenseRepository {
  final AppDatabase db;

  ExpenseRepositoryImpl(this.db);

  ExpenseEntity _versEntite(Expense e) => ExpenseEntity(
        id: e.id,
        date: e.dateDepense,
        categorie: CategorieDepense.depuisCode(e.categorie),
        libelle: e.libelle,
        montant: e.montant,
        modePaiement: e.modePaiement,
        beneficiaire: e.beneficiaire,
        notes: e.notes,
        createdById: e.createdById,
      );

  @override
  Future<List<ExpenseEntity>> getDepenses(
      {DateTime? debut, DateTime? fin}) async {
    final requete = db.select(db.expenses);
    if (debut != null) {
      requete.where((e) => e.dateDepense.isBiggerOrEqualValue(debut));
    }
    if (fin != null) {
      requete.where((e) => e.dateDepense.isSmallerThanValue(fin));
    }
    requete.orderBy([
      (e) => OrderingTerm.desc(e.dateDepense),
      (e) => OrderingTerm.desc(e.id),
    ]);
    final lignes = await requete.get();
    return lignes.map(_versEntite).toList();
  }

  @override
  Future<int> enregistrer(ExpenseEntity d) async {
    final valeurs = ExpensesCompanion(
      dateDepense: Value(d.date),
      categorie: Value(d.categorie.code),
      libelle: Value(d.libelle),
      montant: Value(d.montant),
      modePaiement: Value(d.modePaiement),
      beneficiaire: Value(d.beneficiaire),
      notes: Value(d.notes),
    );
    final id = d.id;
    if (id == null) {
      return db.into(db.expenses).insert(
            valeurs.copyWith(createdById: Value(d.createdById)),
          );
    }
    await (db.update(db.expenses)..where((e) => e.id.equals(id)))
        .write(valeurs);
    return id;
  }

  @override
  Future<void> supprimer(int id) async {
    await (db.delete(db.expenses)..where((e) => e.id.equals(id))).go();
  }

  @override
  Future<double> totalSurPeriode(DateTime debut, DateTime fin) async {
    final somme = db.expenses.montant.sum();
    final requete = db.selectOnly(db.expenses)
      ..addColumns([somme])
      ..where(db.expenses.dateDepense.isBiggerOrEqualValue(debut) &
          db.expenses.dateDepense.isSmallerThanValue(fin));
    final ligne = await requete.getSingle();
    return ligne.read(somme) ?? 0;
  }
}

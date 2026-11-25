import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:malistock_pro/data/local/database.dart';
import 'package:malistock_pro/data/repositories/dashboard_repository_impl.dart';
import 'package:malistock_pro/data/repositories/expense_repository_impl.dart';
import 'package:malistock_pro/domain/entities/expense.dart';
import 'package:malistock_pro/domain/repositories/dashboard_repository.dart';

/// Module Dépenses : enregistrement, modification, suppression, filtre
/// par période et prise en compte dans le tableau de bord.
void main() {
  late AppDatabase db;
  late ExpenseRepositoryImpl repo;
  final now = DateTime.now();
  final ceMois = DateTime(now.year, now.month, 1, 10);
  final moisDernier = DateTime(now.year, now.month - 1, 15);

  setUp(() {
    db = AppDatabase.withExecutor(NativeDatabase.memory());
    repo = ExpenseRepositoryImpl(db);
  });

  tearDown(() => db.close());

  test('créer, modifier, filtrer par période, supprimer', () async {
    final idEdm = await repo.enregistrer(ExpenseEntity(
      date: ceMois,
      categorie: CategorieDepense.electricite,
      libelle: 'Facture EDM',
      montant: 50000,
      beneficiaire: 'EDM',
    ));
    await repo.enregistrer(ExpenseEntity(
      date: ceMois,
      categorie: CategorieDepense.maintenance,
      libelle: 'Réparation climatiseur',
      montant: 20000,
      modePaiement: 'orange_money',
    ));
    await repo.enregistrer(ExpenseEntity(
      date: moisDernier,
      categorie: CategorieDepense.loyer,
      libelle: 'Loyer',
      montant: 100000,
    ));

    final debut = DateTime(now.year, now.month);
    final fin = DateTime(now.year, now.month + 1);
    final duMois = await repo.getDepenses(debut: debut, fin: fin);
    expect(duMois.map((d) => d.libelle),
        unorderedEquals(['Facture EDM', 'Réparation climatiseur']));
    expect(await repo.totalSurPeriode(debut, fin), 70000);
    expect((await repo.getDepenses()).length, 3);

    // Modification : même id, nouveau montant.
    final edm = duMois.firstWhere((d) => d.id == idEdm);
    await repo.enregistrer(ExpenseEntity(
      id: edm.id,
      date: edm.date,
      categorie: edm.categorie,
      libelle: edm.libelle,
      montant: 55000,
      beneficiaire: edm.beneficiaire,
    ));
    expect(await repo.totalSurPeriode(debut, fin), 75000);
    expect((await repo.getDepenses()).length, 3);

    await repo.supprimer(idEdm);
    expect(await repo.totalSurPeriode(debut, fin), 20000);
  });

  test('tableau de bord : dépenses du mois et bénéfice net', () async {
    await repo.enregistrer(ExpenseEntity(
      date: ceMois,
      categorie: CategorieDepense.electricite,
      libelle: 'Facture EDM',
      montant: 50000,
    ));
    await repo.enregistrer(ExpenseEntity(
      date: moisDernier,
      categorie: CategorieDepense.loyer,
      libelle: 'Loyer',
      montant: 100000,
    ));

    final stats =
        await DashboardRepositoryImpl(db).getStats(DashboardPeriode.mois);
    expect(stats.depensesPeriodeSelectionnee, 50000,
        reason: 'seules les dépenses du mois comptent');
    if (stats.beneficePeriodeSelectionnee != null) {
      expect(stats.beneficeNetPeriode,
          stats.beneficePeriodeSelectionnee! - 50000);
    }
  });
}

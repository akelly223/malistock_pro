import 'package:flutter/material.dart';

/// Catégories de dépenses proposées. « Autre » + le libellé couvre tout
/// ce qui n'entre pas dans la liste.
enum CategorieDepense {
  electricite('electricite', 'Électricité', Icons.bolt_rounded),
  eau('eau', 'Eau', Icons.water_drop_outlined),
  loyer('loyer', 'Loyer', Icons.home_work_outlined),
  salaires('salaires', 'Salaires', Icons.badge_outlined),
  maintenance('maintenance', 'Maintenance / réparation', Icons.build_outlined),
  transport('transport', 'Transport / carburant',
      Icons.local_shipping_outlined),
  telephone('telephone', 'Téléphone / Internet', Icons.wifi_rounded),
  fournitures('fournitures', 'Fournitures', Icons.inventory_outlined),
  impots('impots', 'Impôts et taxes', Icons.account_balance_outlined),
  autre('autre', 'Autre', Icons.more_horiz_rounded);

  final String code;
  final String libelle;
  final IconData icone;

  const CategorieDepense(this.code, this.libelle, this.icone);

  static CategorieDepense depuisCode(String code) => values.firstWhere(
        (c) => c.code == code,
        orElse: () => CategorieDepense.autre,
      );
}

class ExpenseEntity {
  /// Null : dépense pas encore enregistrée.
  final int? id;
  final DateTime date;
  final CategorieDepense categorie;
  final String libelle;
  final double montant;
  final String modePaiement;
  final String? beneficiaire;
  final String? notes;
  final int? createdById;

  const ExpenseEntity({
    this.id,
    required this.date,
    required this.categorie,
    required this.libelle,
    required this.montant,
    this.modePaiement = 'especes',
    this.beneficiaire,
    this.notes,
    this.createdById,
  });
}

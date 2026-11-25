import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers/repository_providers.dart';
import '../../app/providers/session_provider.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_text_styles.dart';
import '../../core/constants/db_constants.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/date_formatter.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_text_field.dart';
import '../../core/widgets/empty_state.dart';
import '../../domain/entities/expense.dart';
import '../dashboard/providers/dashboard_provider.dart';

/// Périodes proposées pour consulter les dépenses.
enum PeriodeDepenses {
  ceMois('Ce mois'),
  moisPrecedent('Mois précédent'),
  cetteAnnee('Cette année'),
  tout('Tout');

  final String libelle;
  const PeriodeDepenses(this.libelle);

  /// Bornes [début, fin[ ; null = pas de limite.
  (DateTime?, DateTime?) bornes(DateTime now) => switch (this) {
        PeriodeDepenses.ceMois => (
            DateTime(now.year, now.month),
            DateTime(now.year, now.month + 1),
          ),
        PeriodeDepenses.moisPrecedent => (
            DateTime(now.year, now.month - 1),
            DateTime(now.year, now.month),
          ),
        PeriodeDepenses.cetteAnnee => (
            DateTime(now.year),
            DateTime(now.year + 1),
          ),
        PeriodeDepenses.tout => (null, null),
      };
}

const _modesPaiement = {
  DbConstants.paymentEspeces: 'Espèces',
  DbConstants.paymentOrangeMoney: 'Orange Money',
  DbConstants.paymentMoovMoney: 'Moov Money',
  DbConstants.paymentVirement: 'Virement',
  DbConstants.paymentCheque: 'Chèque',
};

final periodeDepensesProvider =
    StateProvider.autoDispose<PeriodeDepenses>((ref) => PeriodeDepenses.ceMois);

final depensesProvider =
    FutureProvider.autoDispose<List<ExpenseEntity>>((ref) async {
  final periode = ref.watch(periodeDepensesProvider);
  final (debut, fin) = periode.bornes(DateTime.now());
  return ref
      .watch(expenseRepositoryProvider)
      .getDepenses(debut: debut, fin: fin);
});

/// Module Dépenses : toutes les sorties d'argent de l'entreprise qui ne
/// sont pas des achats de marchandise (électricité, loyer, maintenance,
/// salaires...). Réservé admin (liste blanche de [Permissions]).
class ExpensesScreen extends ConsumerStatefulWidget {
  const ExpensesScreen({super.key});

  @override
  ConsumerState<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends ConsumerState<ExpensesScreen> {
  /// Filtre par catégorie (clic sur une pastille du récapitulatif).
  CategorieDepense? _filtre;

  void _snack(String message) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(message)));

  void _rafraichir() {
    ref.invalidate(depensesProvider);
    // Le tableau de bord affiche les dépenses et le bénéfice net.
    ref.invalidate(dashboardStatsProvider);
  }

  Future<void> _ouvrirFormulaire([ExpenseEntity? existante]) async {
    final depense = await showDialog<ExpenseEntity>(
      context: context,
      builder: (_) => _ExpenseFormDialog(existante: existante),
    );
    if (depense == null || !mounted) return;
    try {
      await ref.read(expenseRepositoryProvider).enregistrer(ExpenseEntity(
            id: depense.id,
            date: depense.date,
            categorie: depense.categorie,
            libelle: depense.libelle,
            montant: depense.montant,
            modePaiement: depense.modePaiement,
            beneficiaire: depense.beneficiaire,
            notes: depense.notes,
            createdById: ref.read(sessionProvider)?.id,
          ));
      _rafraichir();
      _snack(existante == null ? 'Dépense enregistrée.' : 'Dépense modifiée.');
    } catch (e) {
      _snack('Impossible d\'enregistrer la dépense : $e');
    }
  }

  Future<void> _supprimer(ExpenseEntity d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Supprimer la dépense ?'),
        content: Text(
            '« ${d.libelle} » — ${CurrencyFormatter.format(d.montant)}\n'
            'Cette action est définitive.'),
        actions: [
          TextButton(
              onPressed: () => context.pop(false),
              child: const Text('Annuler')),
          AppButton(
              label: 'Supprimer',
              isDanger: true,
              onPressed: () => context.pop(true)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ref.read(expenseRepositoryProvider).supprimer(d.id!);
      _rafraichir();
    } catch (e) {
      _snack('Impossible de supprimer la dépense : $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final periode = ref.watch(periodeDepensesProvider);
    final depensesAsync = ref.watch(depensesProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Dépenses'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: AppButton(
              label: 'Nouvelle dépense',
              icon: Icons.add_rounded,
              onPressed: () => _ouvrirFormulaire(),
            ),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              children: [
                for (final p in PeriodeDepenses.values)
                  ChoiceChip(
                    label: Text(p.libelle),
                    selected: p == periode,
                    onSelected: (_) {
                      setState(() => _filtre = null);
                      ref.read(periodeDepensesProvider.notifier).state = p;
                    },
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(
              child: depensesAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text('Erreur : $e')),
                data: (depenses) => _buildContenu(depenses, periode),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContenu(List<ExpenseEntity> depenses, PeriodeDepenses periode) {
    if (depenses.isEmpty) {
      return const EmptyState(
        icon: Icons.payments_outlined,
        message: 'Aucune dépense sur cette période.\n'
            'Cliquez sur « Nouvelle dépense » pour en ajouter une '
            '(électricité, loyer, maintenance...).',
      );
    }

    final total = depenses.fold<double>(0, (s, d) => s + d.montant);
    final parCategorie = <CategorieDepense, double>{};
    for (final d in depenses) {
      parCategorie[d.categorie] = (parCategorie[d.categorie] ?? 0) + d.montant;
    }
    final categoriesTriees = parCategorie.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final affichees = _filtre == null
        ? depenses
        : depenses.where((d) => d.categorie == _filtre).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── Récapitulatif : total + répartition par catégorie ──────────
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('Total dépenses — ${periode.libelle}',
                      style: AppTextStyles.bodyBold),
                  const Spacer(),
                  Text(
                    CurrencyFormatter.format(total),
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: AppColors.danger,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in categoriesTriees)
                    FilterChip(
                      avatar: Icon(e.key.icone, size: 16),
                      label: Text('${e.key.libelle} · '
                          '${CurrencyFormatter.format(e.value)}'),
                      selected: _filtre == e.key,
                      onSelected: (sel) =>
                          setState(() => _filtre = sel ? e.key : null),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // ── Liste ──────────────────────────────────────────────────────
        Expanded(
          child: ListView.separated(
            itemCount: affichees.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, i) => _ExpenseTile(
              depense: affichees[i],
              onModifier: () => _ouvrirFormulaire(affichees[i]),
              onSupprimer: () => _supprimer(affichees[i]),
            ),
          ),
        ),
      ],
    );
  }
}

class _ExpenseTile extends StatelessWidget {
  final ExpenseEntity depense;
  final VoidCallback onModifier;
  final VoidCallback onSupprimer;

  const _ExpenseTile({
    required this.depense,
    required this.onModifier,
    required this.onSupprimer,
  });

  @override
  Widget build(BuildContext context) {
    final d = depense;
    final details = [
      DateFormatter.formatDate(d.date),
      d.categorie.libelle,
      if (d.beneficiaire != null) d.beneficiaire!,
      _modesPaiement[d.modePaiement] ?? d.modePaiement,
    ].join(' · ');

    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onModifier,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: AppColors.primaryLight,
                child: Icon(d.categorie.icone,
                    size: 18, color: AppColors.primary),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(d.libelle, style: AppTextStyles.bodyBold),
                    const SizedBox(height: 2),
                    Text(details, style: AppTextStyles.caption),
                    if (d.notes != null)
                      Text(d.notes!,
                          style: AppTextStyles.caption
                              .copyWith(fontStyle: FontStyle.italic)),
                  ],
                ),
              ),
              Text(CurrencyFormatter.format(d.montant),
                  style: AppTextStyles.bodyBold),
              const SizedBox(width: 8),
              IconButton(
                icon: const Icon(Icons.edit_outlined),
                tooltip: 'Modifier',
                onPressed: onModifier,
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                tooltip: 'Supprimer',
                onPressed: onSupprimer,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Formulaire de saisie / modification d'une dépense. Retourne la
/// dépense saisie (sans l'enregistrer) ou null si annulé.
class _ExpenseFormDialog extends StatefulWidget {
  final ExpenseEntity? existante;
  const _ExpenseFormDialog({this.existante});

  @override
  State<_ExpenseFormDialog> createState() => _ExpenseFormDialogState();
}

class _ExpenseFormDialogState extends State<_ExpenseFormDialog> {
  late DateTime _date;
  late CategorieDepense _categorie;
  late String _mode;
  late final TextEditingController _libelle;
  late final TextEditingController _montant;
  late final TextEditingController _beneficiaire;
  late final TextEditingController _notes;
  String? _erreur;

  @override
  void initState() {
    super.initState();
    final e = widget.existante;
    _date = e?.date ?? DateTime.now();
    _categorie = e?.categorie ?? CategorieDepense.electricite;
    _mode = e?.modePaiement ?? DbConstants.paymentEspeces;
    _libelle = TextEditingController(text: e?.libelle);
    _montant = TextEditingController(
        text: e == null ? '' : e.montant.toStringAsFixed(0));
    _beneficiaire = TextEditingController(text: e?.beneficiaire);
    _notes = TextEditingController(text: e?.notes);
  }

  @override
  void dispose() {
    _libelle.dispose();
    _montant.dispose();
    _beneficiaire.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _choisirDate() async {
    final choisie = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      locale: const Locale('fr', 'FR'),
    );
    if (choisie != null) setState(() => _date = choisie);
  }

  String? _texte(TextEditingController c) =>
      c.text.trim().isEmpty ? null : c.text.trim();

  void _valider() {
    final montant =
        double.tryParse(_montant.text.replaceAll(' ', '').replaceAll(',', '.'));
    if (montant == null || montant <= 0) {
      setState(() => _erreur = 'Saisissez un montant supérieur à 0.');
      return;
    }
    context.pop(ExpenseEntity(
      id: widget.existante?.id,
      date: _date,
      categorie: _categorie,
      // Libellé vide : on reprend le nom de la catégorie.
      libelle: _texte(_libelle) ?? _categorie.libelle,
      montant: montant,
      modePaiement: _mode,
      beneficiaire: _texte(_beneficiaire),
      notes: _texte(_notes),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existante == null
          ? 'Nouvelle dépense'
          : 'Modifier la dépense'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<CategorieDepense>(
                      initialValue: _categorie,
                      decoration:
                          const InputDecoration(labelText: 'Catégorie'),
                      items: [
                        for (final c in CategorieDepense.values)
                          DropdownMenuItem(
                            value: c,
                            child: Row(children: [
                              Icon(c.icone, size: 18),
                              const SizedBox(width: 8),
                              Text(c.libelle),
                            ]),
                          ),
                      ],
                      onChanged: (c) => setState(() => _categorie = c!),
                    ),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.calendar_today_outlined, size: 18),
                    label: Text(DateFormatter.formatDate(_date)),
                    onPressed: _choisirDate,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              AppTextField(
                label: 'Libellé',
                hint: 'Ex : Facture EDM novembre, réparation climatiseur',
                controller: _libelle,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: AppTextField(
                      label: 'Montant (FCFA)',
                      controller: _montant,
                      keyboardType: TextInputType.number,
                      autofocus: true,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _mode,
                      decoration:
                          const InputDecoration(labelText: 'Payé par'),
                      items: [
                        for (final m in _modesPaiement.entries)
                          DropdownMenuItem(value: m.key, child: Text(m.value)),
                      ],
                      onChanged: (m) => setState(() => _mode = m!),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              AppTextField(
                label: 'Bénéficiaire (facultatif)',
                hint: 'Ex : EDM, technicien, propriétaire',
                controller: _beneficiaire,
              ),
              const SizedBox(height: 12),
              AppTextField(
                label: 'Notes (facultatif)',
                controller: _notes,
                maxLines: 2,
              ),
              if (_erreur != null) ...[
                const SizedBox(height: 10),
                Text(_erreur!,
                    style: const TextStyle(
                        color: AppColors.danger, fontWeight: FontWeight.w600)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => context.pop(), child: const Text('Annuler')),
        AppButton(label: 'Enregistrer', onPressed: _valider),
      ],
    );
  }
}

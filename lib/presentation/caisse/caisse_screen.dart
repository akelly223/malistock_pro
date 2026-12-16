import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/repository_providers.dart';
import '../../app/providers/session_provider.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_text_styles.dart';
import '../../core/permissions/permissions.dart';
import '../../core/services/caisse_pdf_service.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/date_formatter.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_text_field.dart';
import '../../core/widgets/empty_state.dart';
import '../../domain/entities/caisse.dart';
import 'providers/caisse_provider.dart';

void _rafraichir(WidgetRef ref) {
  ref.invalidate(maCaisseProvider);
  ref.invalidate(caissesDuJourProvider);
  ref.invalidate(caissesOublieesProvider);
}

void _message(BuildContext context, String texte) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(texte)));

/// Accepte « 25 000 » et « 25000 ». `null` si ce n'est pas un montant.
double? lireMontant(String saisie) {
  final m = double.tryParse(
      saisie.replaceAll(RegExp(r'\s'), '').replaceAll(',', '.'));
  return m == null || m < 0 || !m.isFinite ? null : m;
}

Future<void> _imprimer(BuildContext context, WidgetRef ref, String titre,
    List<CaisseSessionEntity> caisses) async {
  try {
    final settings = await ref.read(settingsRepositoryProvider).getSettings();
    await CaissePdfService.imprimer(
        nomEntreprise: settings.nomEntreprise, titre: titre, caisses: caisses);
  } catch (e) {
    if (context.mounted) _message(context, 'Erreur impression : $e');
  }
}

/// Menu Caisse. Un vendeur y voit la sienne ; l'administrateur voit en
/// plus celles de tout le monde, jour par jour.
class CaisseScreen extends ConsumerWidget {
  const CaisseScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final admin =
        Permissions.peutVoirToutesLesCaisses(ref.watch(sessionProvider));
    if (!admin) {
      return Scaffold(
        appBar: AppBar(title: const Text('Ma caisse')),
        body: const MaCaisse(),
      );
    }
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Caisse'),
          bottom: const TabBar(tabs: [
            Tab(text: 'Toutes les caisses'),
            Tab(text: 'Ma caisse'),
          ]),
        ),
        body: const TabBarView(children: [_ToutesLesCaisses(), MaCaisse()]),
      ),
    );
  }
}

/// Sur un poste vendeur, remplace une page de vente par l'ouverture de
/// caisse tant que celle-ci n'est pas faite. Sans effet ailleurs.
class CaisseRequise extends ConsumerWidget {
  final Widget child;
  const CaisseRequise({super.key, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!Permissions.posteVendeur) return child;
    final caisse = ref.watch(maCaisseProvider);
    // `skipLoadingOnRefresh` (défaut) : un rafraîchissement réseau ne
    // démonte donc jamais une vente en cours de saisie. Une erreur
    // (coupure) non plus, si la caisse était ouverte juste avant.
    if (caisse.valueOrNull != null) return child;
    return Scaffold(
      appBar: AppBar(title: const Text('Ouvrez votre caisse')),
      body: const MaCaisse(),
    );
  }
}

class MaCaisse extends ConsumerWidget {
  const MaCaisse({super.key});

  Future<void> _mouvement(BuildContext context, WidgetRef ref) async {
    final r = await showDialog<({bool sortie, double montant, String libelle})>(
      context: context,
      builder: (_) => const _MouvementDialog(),
    );
    if (r == null || !context.mounted) return;
    try {
      await ref.read(caisseRepositoryProvider).mouvementManuel(
            userId: ref.read(sessionProvider)!.id,
            sortie: r.sortie,
            montant: r.montant,
            libelle: r.libelle,
          );
      _rafraichir(ref);
    } catch (e) {
      if (context.mounted) _message(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref.watch(maCaisseProvider).when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(
            child: EmptyState(
              icon: Icons.error_outline,
              message: '$e',
              action: AppButton(
                  label: 'Réessayer', onPressed: () => _rafraichir(ref)),
            ),
          ),
          data: (caisse) => caisse == null
              ? const _Ouverture()
              : ListView(
                  padding: const EdgeInsets.all(24),
                  children: [
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        AppButton(
                          label: 'Clôturer ma caisse',
                          icon: Icons.lock_clock_rounded,
                          onPressed: () => _cloturer(context, ref, caisse),
                        ),
                        AppButton(
                          label: 'Entrée / sortie d\'argent',
                          icon: Icons.swap_vert_rounded,
                          isOutlined: true,
                          onPressed: () => _mouvement(context, ref),
                        ),
                        AppButton(
                          label: 'Imprimer',
                          icon: Icons.print_outlined,
                          isOutlined: true,
                          onPressed: () => _imprimer(
                              context, ref, 'Rapport de caisse', [caisse]),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    _CaisseCard(caisse: caisse, ouvertParDefaut: true),
                  ],
                ),
        );
  }
}

class _Ouverture extends ConsumerStatefulWidget {
  const _Ouverture();
  @override
  ConsumerState<_Ouverture> createState() => _OuvertureState();
}

class _OuvertureState extends ConsumerState<_Ouverture> {
  final _fond = TextEditingController(text: '0');
  bool _occupe = false;
  String? _erreur;

  @override
  void dispose() {
    _fond.dispose();
    super.dispose();
  }

  Future<void> _ouvrir() async {
    final fond = lireMontant(_fond.text);
    if (fond == null) {
      setState(() => _erreur = 'Saisissez un montant, par exemple 25000.');
      return;
    }
    setState(() {
      _occupe = true;
      _erreur = null;
    });
    final user = ref.read(sessionProvider)!;
    try {
      await ref
          .read(caisseRepositoryProvider)
          .ouvrir(userId: user.id, userNom: user.nom, fondInitial: fond);
      if (mounted) _rafraichir(ref);
    } catch (e) {
      if (mounted) setState(() => _erreur = '$e');
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.point_of_sale_rounded,
                    size: 48, color: AppColors.primary),
                const SizedBox(height: 16),
                Text('Votre caisse est fermée',
                    style: AppTextStyles.h2, textAlign: TextAlign.center),
                const SizedBox(height: 8),
                Text(
                    'Comptez l\'argent déjà présent (la monnaie de départ), '
                    'puis ouvrez votre caisse.',
                    style: AppTextStyles.caption,
                    textAlign: TextAlign.center),
                const SizedBox(height: 24),
                AppTextField(
                  label: 'Fond de caisse (FCFA)',
                  controller: _fond,
                  keyboardType: TextInputType.number,
                ),
                if (_erreur != null) ...[
                  const SizedBox(height: 12),
                  Text(_erreur!,
                      style: const TextStyle(color: AppColors.danger)),
                ],
                const SizedBox(height: 20),
                AppButton(
                  label: 'Ouvrir ma caisse',
                  icon: Icons.lock_open_rounded,
                  isLoading: _occupe,
                  onPressed: _ouvrir,
                ),
              ],
            ),
          ),
        ),
      );
}

Future<void> _cloturer(
    BuildContext context, WidgetRef ref, CaisseSessionEntity caisse) async {
  final r = await showDialog<({double comptees, String? note})>(
    context: context,
    builder: (_) => _ClotureDialog(caisse: caisse),
  );
  if (r == null || !context.mounted) return;
  try {
    final cloturee = await ref.read(caisseRepositoryProvider).cloturer(
        userId: caisse.userId, especesComptees: r.comptees, note: r.note);
    if (!context.mounted) return;
    final ecart = cloturee.ecart!;
    // Affiché AVANT de rafraîchir : sinon l'écran d'origine disparaît.
    final imprimer = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Caisse clôturée'),
        content: Text(
          'Espèces attendues : '
          '${CurrencyFormatter.format(cloturee.especesAttendues)}\n'
          'Espèces comptées : ${CurrencyFormatter.format(r.comptees)}\n\n'
          '${ecart.abs() < 0.5 ? 'Aucun écart.' : ecart > 0 ? 'Il y a ${CurrencyFormatter.format(ecart)} en trop.' : 'Il manque ${CurrencyFormatter.format(-ecart)}.'}',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Fermer')),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Imprimer')),
        ],
      ),
    );
    if (imprimer == true && context.mounted) {
      await _imprimer(context, ref, 'Clôture de caisse', [cloturee]);
    }
  } catch (e) {
    if (context.mounted) _message(context, '$e');
  } finally {
    if (context.mounted) _rafraichir(ref);
  }
}

class _ClotureDialog extends StatefulWidget {
  final CaisseSessionEntity caisse;
  const _ClotureDialog({required this.caisse});
  @override
  State<_ClotureDialog> createState() => _ClotureDialogState();
}

class _ClotureDialogState extends State<_ClotureDialog> {
  final _comptees = TextEditingController();
  final _note = TextEditingController();
  String? _erreur;

  @override
  void dispose() {
    _comptees.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('Clôturer la caisse de ${widget.caisse.userNom}'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Comptez toutes les espèces de la caisse, fond de '
                  'départ compris. Une caisse clôturée ne peut plus être '
                  'modifiée.'),
              const SizedBox(height: 16),
              AppTextField(
                label: 'Espèces comptées (FCFA)',
                controller: _comptees,
                keyboardType: TextInputType.number,
                autofocus: true,
              ),
              const SizedBox(height: 14),
              AppTextField(
                  label: 'Remarque (optionnel)',
                  controller: _note,
                  hint: 'Ex: erreur de monnaie'),
              if (_erreur != null) ...[
                const SizedBox(height: 12),
                Text(_erreur!,
                    style: const TextStyle(color: AppColors.danger)),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Annuler')),
          FilledButton(
            onPressed: () {
              final m = lireMontant(_comptees.text);
              if (m == null) {
                setState(() => _erreur = 'Saisissez le montant compté.');
                return;
              }
              final note = _note.text.trim();
              Navigator.of(context)
                  .pop((comptees: m, note: note.isEmpty ? null : note));
            },
            child: const Text('Clôturer'),
          ),
        ],
      );
}

class _MouvementDialog extends StatefulWidget {
  const _MouvementDialog();
  @override
  State<_MouvementDialog> createState() => _MouvementDialogState();
}

class _MouvementDialogState extends State<_MouvementDialog> {
  final _montant = TextEditingController();
  final _libelle = TextEditingController();
  bool _sortie = true;
  String? _erreur;

  @override
  void dispose() {
    _montant.dispose();
    _libelle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Entrée / sortie d\'argent'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('Sortie')),
                  ButtonSegment(value: false, label: Text('Entrée')),
                ],
                selected: {_sortie},
                onSelectionChanged: (s) => setState(() => _sortie = s.first),
              ),
              const SizedBox(height: 16),
              AppTextField(
                  label: 'Montant en espèces (FCFA)',
                  controller: _montant,
                  keyboardType: TextInputType.number),
              const SizedBox(height: 14),
              AppTextField(
                  label: 'Motif',
                  controller: _libelle,
                  hint: _sortie
                      ? 'Ex: remis au patron, achat de sachets'
                      : 'Ex: monnaie ajoutée'),
              if (_erreur != null) ...[
                const SizedBox(height: 12),
                Text(_erreur!,
                    style: const TextStyle(color: AppColors.danger)),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Annuler')),
          FilledButton(
            onPressed: () {
              final m = lireMontant(_montant.text);
              final libelle = _libelle.text.trim();
              if (m == null || m == 0 || libelle.isEmpty) {
                setState(() => _erreur = 'Saisissez un montant et un motif.');
                return;
              }
              Navigator.of(context)
                  .pop((sortie: _sortie, montant: m, libelle: libelle));
            },
            child: const Text('Enregistrer'),
          ),
        ],
      );
}

class _ToutesLesCaisses extends ConsumerWidget {
  const _ToutesLesCaisses();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jour = ref.watch(jourCaissesProvider);
    final caisses = ref.watch(caissesDuJourProvider);
    final oubliees = ref.watch(caissesOublieesProvider).valueOrNull ?? const [];
    void aller(DateTime d) => ref.read(jourCaissesProvider.notifier).state = d;
    final titre = 'Caisses du ${DateFormatter.formatDate(jour)}';

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Jour précédent',
              icon: const Icon(Icons.chevron_left_rounded),
              onPressed: () =>
                  aller(DateTime(jour.year, jour.month, jour.day - 1)),
            ),
            TextButton.icon(
              icon: const Icon(Icons.calendar_today_rounded, size: 18),
              label: Text(DateFormatter.formatDate(jour)),
              onPressed: () async {
                final d = await showDatePicker(
                  context: context,
                  initialDate: jour,
                  firstDate: DateTime(2020),
                  lastDate: DateTime.now().add(const Duration(days: 1)),
                );
                if (d != null) aller(d);
              },
            ),
            IconButton(
              tooltip: 'Jour suivant',
              icon: const Icon(Icons.chevron_right_rounded),
              onPressed: () =>
                  aller(DateTime(jour.year, jour.month, jour.day + 1)),
            ),
            const Spacer(),
            AppButton(
              label: 'Imprimer',
              icon: Icons.print_outlined,
              isOutlined: true,
              onPressed: (caisses.valueOrNull ?? const []).isEmpty
                  ? null
                  : () => _imprimer(context, ref, titre, caisses.value!),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (oubliees.isNotEmpty) ...[
          Text('Caisses jamais clôturées (jours précédents)',
              style: AppTextStyles.bodyBold
                  .copyWith(color: AppColors.danger)),
          const SizedBox(height: 8),
          for (final c in oubliees) _CaisseCard(caisse: c, admin: true),
          const SizedBox(height: 16),
        ],
        ...caisses.when(
          loading: () => const [Center(child: CircularProgressIndicator())],
          error: (e, _) => [Text('Erreur : $e')],
          data: (liste) {
            if (liste.isEmpty) {
              return const [
                EmptyState(
                  icon: Icons.point_of_sale_rounded,
                  message: 'Aucune caisse ouverte ce jour-là.',
                ),
              ];
            }
            final totaux = <String, double>{};
            for (final c in liste) {
              c.totauxParMode.forEach(
                  (mode, m) => totaux[mode] = (totaux[mode] ?? 0) + m);
            }
            return [
              Text('Total de la journée', style: AppTextStyles.bodyBold),
              const SizedBox(height: 8),
              _Totaux(totaux: totaux),
              const SizedBox(height: 20),
              for (final c in liste) _CaisseCard(caisse: c, admin: true),
            ];
          },
        ),
      ],
    );
  }
}

class _Totaux extends StatelessWidget {
  final Map<String, double> totaux;
  const _Totaux({required this.totaux});

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (totaux.isEmpty)
            Text('Aucune opération', style: AppTextStyles.caption),
          for (final e in totaux.entries)
            Chip(
                label: Text('${libellesModesPaiement[e.key] ?? e.key} : '
                    '${CurrencyFormatter.format(e.value)}')),
        ],
      );
}

class _CaisseCard extends ConsumerWidget {
  final CaisseSessionEntity caisse;
  final bool admin;
  final bool ouvertParDefaut;
  const _CaisseCard({
    required this.caisse,
    this.admin = false,
    this.ouvertParDefaut = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = caisse;
    final ecart = c.ecart;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ExpansionTile(
        key: PageStorageKey('caisse_${c.id}'),
        initiallyExpanded: ouvertParDefaut,
        leading: Icon(
            c.estOuverte ? Icons.lock_open_rounded : Icons.lock_rounded,
            color: c.estOuverte ? AppColors.success : AppColors.textSecondary),
        title: Text(c.userNom, style: AppTextStyles.bodyBold),
        subtitle: Text(
            'Ouverte le ${DateFormatter.formatDateTime(c.dateOuverture)}'
            '${c.estOuverte ? '' : ' · clôturée le ${DateFormatter.formatDateTime(c.dateCloture!)}'}'),
        trailing: ecart == null
            ? Text('${CurrencyFormatter.format(c.especesAttendues)}\nen espèces',
                textAlign: TextAlign.end)
            : Text(
                ecart.abs() < 0.5
                    ? 'Aucun écart'
                    : 'Écart ${ecart > 0 ? '+' : ''}'
                        '${CurrencyFormatter.format(ecart)}',
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: ecart.abs() < 0.5
                        ? AppColors.success
                        : AppColors.danger)),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
              'Fond de départ : ${CurrencyFormatter.format(c.fondInitial)}   ·   '
              'Espèces attendues : '
              '${CurrencyFormatter.format(c.especesAttendues)}'
              '${c.especesComptees == null ? '' : '   ·   Comptées : ${CurrencyFormatter.format(c.especesComptees!)}'}'),
          if (c.note != null) Text('Remarque : ${c.note}'),
          const SizedBox(height: 8),
          _Totaux(totaux: c.totauxParMode),
          if (admin)
            Row(
              children: [
                TextButton.icon(
                  icon: const Icon(Icons.print_outlined, size: 18),
                  label: const Text('Imprimer'),
                  onPressed: () => _imprimer(
                      context, ref, 'Caisse de ${c.userNom}', [c]),
                ),
                if (c.estOuverte)
                  TextButton.icon(
                    icon: const Icon(Icons.lock_clock_rounded, size: 18),
                    label: const Text('Clôturer'),
                    onPressed: () => _cloturer(context, ref, c),
                  ),
              ],
            ),
          const Divider(),
          for (final m in c.mouvements)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  SizedBox(
                      width: 130,
                      child: Text(DateFormatter.formatDateTime(m.date),
                          style: AppTextStyles.caption)),
                  Expanded(
                      child: Text([
                    m.type.libelle,
                    if (m.documentNumero != null) m.documentNumero!,
                    if (m.libelle != null) m.libelle!,
                    libellesModesPaiement[m.modePaiement] ?? m.modePaiement,
                  ].join(' · '))),
                  Text(CurrencyFormatter.format(m.montant),
                      style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: m.montant < 0 ? AppColors.danger : null)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

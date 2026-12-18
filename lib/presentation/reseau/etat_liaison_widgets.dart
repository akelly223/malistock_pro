import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/poste_vendeur_provider.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_text_styles.dart';
import '../../core/reseau/connexion_poste.dart';

/// Bandeau d'un poste vendeur : liaison perdue, ou PC admin en lecture
/// seule. Invisible quand tout va bien et sur le PC admin.
class BandeauLiaison extends ConsumerWidget {
  const BandeauLiaison({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connexion = ref.watch(posteVendeurProvider);
    if (connexion == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([connexion.etat, connexion.lectureSeule]),
      builder: (context, _) {
        if (connexion.etat.value == EtatLiaison.reconnexion) {
          return const _Bandeau(
            icone: Icons.wifi_off_rounded,
            message: 'Connexion au PC admin perdue. Votre saisie est '
                'conservée, reconnexion automatique en cours...',
          );
        }
        if (connexion.lectureSeule.value) {
          return const _Bandeau(
            icone: Icons.lock_rounded,
            message: 'Le PC admin est en lecture seule : sa licence doit être '
                'activée avant d\'enregistrer une vente.',
          );
        }
        return const SizedBox.shrink();
      },
    );
  }
}

class _Bandeau extends StatelessWidget {
  final IconData icone;
  final String message;
  const _Bandeau({required this.icone, required this.message});

  @override
  Widget build(BuildContext context) => Material(
        color: AppColors.danger,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          child: Row(
            children: [
              Icon(icone, color: Colors.white, size: 20),
              const SizedBox(width: 10),
              Expanded(
                  child: Text(message,
                      style: const TextStyle(color: Colors.white))),
            ],
          ),
        ),
      );
}

/// Sur l'écran de connexion d'un poste vendeur : état de la liaison, et
/// de quoi repartir si le PC admin a changé.
class EtatLiaisonConnexion extends ConsumerWidget {
  const EtatLiaisonConnexion({super.key});

  Future<void> _quitter(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ne plus utiliser ce PC comme poste vendeur ?'),
        content: const Text(
            'Aucune donnée n\'est perdue : tout est sur le PC admin. Pour le '
            'reconnecter, il faudra saisir à nouveau le code de connexion.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Déconnecter ce PC')),
        ],
      ),
    );
    if (ok == true) await ref.read(posteVendeurProvider.notifier).quitter();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connexion = ref.watch(posteVendeurProvider);
    if (connexion == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([
        connexion.etat,
        connexion.probleme,
        connexion.sessionTerminee,
        connexion.adresseActuelle,
      ]),
      builder: (context, _) {
        final connecte = connexion.etat.value == EtatLiaison.connecte;
        final detail = connecte
            ? connexion.sessionTerminee.value
            : connexion.probleme.value;
        return Container(
          margin: const EdgeInsets.only(bottom: 20),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: connecte ? AppColors.successLight : AppColors.warningLight,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(connecte ? Icons.link_rounded : Icons.sync_rounded,
                      size: 18,
                      color: connecte ? AppColors.success : AppColors.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      connecte
                          ? 'Poste vendeur relié au PC admin'
                          : 'Recherche du PC admin '
                              '(${connexion.adresseActuelle.value})...',
                      style: AppTextStyles.bodyBold,
                    ),
                  ),
                ],
              ),
              if (detail != null) ...[
                const SizedBox(height: 6),
                Text(detail, style: AppTextStyles.caption),
              ],
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => _quitter(context, ref),
                  child: const Text('Ne plus utiliser comme poste vendeur'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

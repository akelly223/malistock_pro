import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/serveur_postes_provider.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_text_styles.dart';
import '../../core/reseau/decouverte.dart';
import '../../core/reseau/protocole_poste.dart';
import '../../core/utils/date_formatter.dart';

/// Paramètres › Postes vendeurs (PC admin).
class PostesVendeursOnglet extends ConsumerStatefulWidget {
  const PostesVendeursOnglet({super.key});

  @override
  ConsumerState<PostesVendeursOnglet> createState() =>
      _PostesVendeursOngletState();
}

class _PostesVendeursOngletState extends ConsumerState<PostesVendeursOnglet> {
  List<String> _adresses = const [];
  bool _occupe = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      await ref.read(serveurPostesProvider.notifier).charger();
      final adresses = await Decouverte.adressesLocales();
      if (mounted) setState(() => _adresses = adresses);
    });
  }

  Future<void> _executer(Future<void> Function() action) async {
    setState(() => _occupe = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  Future<void> _changerCode() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Créer un nouveau code ?'),
        content: const Text(
            'Tous les postes vendeurs seront déconnectés. Il faudra saisir le '
            'nouveau code sur chacun d\'eux. Utile si un PC a été perdu ou '
            'volé.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Nouveau code')),
        ],
      ),
    );
    if (ok == true) {
      await _executer(ref.read(serveurPostesProvider.notifier).changerCode);
    }
  }

  @override
  Widget build(BuildContext context) {
    final etat = ref.watch(serveurPostesProvider);
    final notifier = ref.read(serveurPostesProvider.notifier);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Multi-postes', style: AppTextStyles.h3),
                subtitle: const Text(
                    'D\'autres PC de la boutique vendent en même temps, sur le '
                    'même stock. Ce PC doit rester allumé, avec ce dossier '
                    'ouvert. Internet n\'est pas nécessaire.'),
                value: etat.active,
                onChanged: _occupe
                    ? null
                    : (v) => _executer(() => notifier.activer(v)),
              ),
              if (etat.erreur != null) ...[
                const SizedBox(height: 12),
                Text(etat.erreur!,
                    style: const TextStyle(color: AppColors.danger)),
              ],
              if (etat.active) ...[
                const Divider(height: 40),
                Text('Relier un poste vendeur', style: AppTextStyles.h3),
                const SizedBox(height: 8),
                const Text(
                    '1. Créez un compte « Employé » par vendeur (menu '
                    'Utilisateurs).\n'
                    '2. Installez la même version de MaliStock Pro sur le PC '
                    'vendeur.\n'
                    '3. Sur son écran d\'accueil, cliquez sur « Connecter ce '
                    'PC comme poste vendeur » et saisissez :'),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: AppColors.primaryLight,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Code de connexion', style: AppTextStyles.caption),
                      Row(
                        children: [
                          Expanded(
                            child: SelectableText(
                              ProtocolePoste.formaterCode(etat.code),
                              style: const TextStyle(
                                  fontSize: 22,
                                  fontFamily: 'Consolas',
                                  fontWeight: FontWeight.w700),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Copier',
                            icon: const Icon(Icons.copy_rounded),
                            onPressed: () => Clipboard.setData(ClipboardData(
                                text: ProtocolePoste.formaterCode(etat.code))),
                          ),
                          IconButton(
                            tooltip: 'Nouveau code',
                            icon: const Icon(Icons.autorenew_rounded),
                            onPressed: _occupe ? null : _changerCode,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text('Adresse de ce PC', style: AppTextStyles.caption),
                      SelectableText(
                        _adresses.isEmpty
                            ? 'Aucun réseau détecté'
                            : _adresses.join('   ou   '),
                        style: AppTextStyles.bodyBold,
                      ),
                    ],
                  ),
                ),
                const Divider(height: 40),
                Text('Postes connectés (${etat.postes.length})',
                    style: AppTextStyles.h3),
                const SizedBox(height: 8),
                if (etat.postes.isEmpty)
                  Text(
                      etat.enMarche
                          ? 'Aucun poste connecté pour le moment.'
                          : 'Le multi-postes n\'est pas démarré.',
                      style: AppTextStyles.caption),
                for (final poste in etat.postes)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.computer_rounded,
                        color: AppColors.primary),
                    title: Text(poste.vendeur == null
                        ? poste.nom
                        : '${poste.vendeur} (${poste.nom})'),
                    subtitle: Text(
                        '${poste.vendeur == null ? 'Aucun vendeur connecté · ' : ''}'
                        '${poste.adresse} · depuis '
                        '${DateFormatter.formatDateTime(poste.depuis)}'),
                    trailing: TextButton(
                      onPressed: () => notifier.deconnecter(poste.id),
                      child: const Text('Déconnecter'),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

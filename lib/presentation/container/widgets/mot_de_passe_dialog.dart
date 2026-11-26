import 'package:flutter/material.dart';

import '../../../app/theme/app_colors.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_text_field.dart';

/// Retour explicite de [demanderMotDePasse] quand l'utilisateur choisit
/// de ne PAS protéger le fichier (à distinguer de `null` = annulé).
const String motDePasseAucun = '';

/// Dialogue de définition (ou de changement si [motDePasseActuel] est
/// non vide) du mot de passe du fichier ouvert : exige l'ancien mot de
/// passe, une longueur minimale, et une double saisie identique.
///
/// Retourne le nouveau mot de passe, ou `null` si annulé.
Future<String?> demanderNouveauMotDePasse(
  BuildContext context, {
  String? motDePasseActuel,
  int longueurMinimale = 8,
  String? explication,
}) {
  final aUnActuel = motDePasseActuel != null && motDePasseActuel.isNotEmpty;
  final actuelCtrl = TextEditingController();
  final nouveauCtrl = TextEditingController();
  final confirmCtrl = TextEditingController();
  String? erreur;

  return showDialog<String?>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        void valider() {
          if (aUnActuel && actuelCtrl.text != motDePasseActuel) {
            setState(() => erreur = 'Mot de passe actuel incorrect.');
          } else if (nouveauCtrl.text.length < longueurMinimale) {
            setState(() => erreur =
                'Le mot de passe doit contenir au moins $longueurMinimale caractères.');
          } else if (nouveauCtrl.text != confirmCtrl.text) {
            setState(() =>
                erreur = 'Les deux mots de passe ne sont pas identiques.');
          } else {
            Navigator.of(ctx).pop(nouveauCtrl.text);
          }
        }

        return AlertDialog(
          title: Text(aUnActuel
              ? 'Changer le mot de passe'
              : 'Définir un mot de passe'),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (explication != null) ...[
                  Text(explication, style: const TextStyle(fontSize: 13)),
                  const SizedBox(height: 12),
                ],
                if (aUnActuel) ...[
                  AppTextField(
                    label: 'Mot de passe actuel',
                    controller: actuelCtrl,
                    obscureText: true,
                    autofocus: true,
                  ),
                  const SizedBox(height: 10),
                ],
                AppTextField(
                  label:
                      'Nouveau mot de passe ($longueurMinimale caractères min.)',
                  controller: nouveauCtrl,
                  obscureText: true,
                  autofocus: !aUnActuel,
                ),
                const SizedBox(height: 10),
                AppTextField(
                  label: 'Confirmer le mot de passe',
                  controller: confirmCtrl,
                  obscureText: true,
                ),
                if (erreur != null) ...[
                  const SizedBox(height: 10),
                  Text(erreur!,
                      style: const TextStyle(color: AppColors.danger)),
                ],
                const SizedBox(height: 12),
                const Text(
                  'Attention : si vous oubliez ce mot de passe, votre fichier '
                  'et vos sauvegardes seront définitivement inaccessibles. '
                  'Aucune récupération n\'est possible. Notez-le en lieu sûr.',
                  style: TextStyle(fontSize: 12, color: AppColors.danger),
                ),
                if (aUnActuel) ...[
                  const SizedBox(height: 8),
                  const Text(
                    'Les sauvegardes déjà créées restent protégées par '
                    'l\'ancien mot de passe.',
                    style: TextStyle(fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(null),
              child: const Text('Annuler'),
            ),
            AppButton(label: 'Valider', onPressed: valider),
          ],
        );
      },
    ),
  );
}

/// Dialogue de saisie d'un mot de passe optionnel.
///
/// - En mode [creation] : propose une case à cocher "Protéger par un
///   mot de passe" et affiche l'avertissement de non-récupération.
/// - Sinon (ouverture d'un fichier déjà protégé) : demande directement
///   le mot de passe, avec un message d'erreur si [erreurPrecedente].
///
/// Retourne `null` si annulé, [motDePasseAucun] si explicitement aucun
/// mot de passe choisi, ou le mot de passe saisi sinon.
Future<String?> demanderMotDePasse(
  BuildContext context, {
  required bool creation,
  bool erreurPrecedente = false,
  String? titre,
}) {
  final controller = TextEditingController();
  var proteger = !creation;

  return showDialog<String?>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text(titre ??
            (creation
                ? 'Protéger ce dossier par un mot de passe ?'
                : 'Mot de passe requis')),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (erreurPrecedente) ...[
                const Text(
                  'Mot de passe incorrect. Réessayez.',
                  style: TextStyle(color: AppColors.danger),
                ),
                const SizedBox(height: 12),
              ],
              if (creation)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: proteger,
                  onChanged: (v) => setState(() => proteger = v ?? false),
                  title: const Text('Protéger par un mot de passe'),
                ),
              if (!creation || proteger) ...[
                const SizedBox(height: 4),
                AppTextField(
                  label: 'Mot de passe',
                  controller: controller,
                  obscureText: true,
                  autofocus: true,
                ),
              ],
              if (creation && proteger) ...[
                const SizedBox(height: 12),
                const Text(
                  'Attention : si vous oubliez ce mot de passe, vos '
                  'données seront définitivement inaccessibles. Aucune '
                  'récupération n\'est possible, y compris depuis une '
                  'sauvegarde.',
                  style: TextStyle(fontSize: 12, color: AppColors.danger),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('Annuler'),
          ),
          AppButton(
            label: creation ? 'Continuer' : 'Valider',
            onPressed: () {
              if (creation && !proteger) {
                Navigator.of(ctx).pop(motDePasseAucun);
                return;
              }
              Navigator.of(ctx).pop(controller.text);
            },
          ),
        ],
      ),
    ),
  );
}

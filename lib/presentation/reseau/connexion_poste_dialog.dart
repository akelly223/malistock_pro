import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/poste_vendeur_provider.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_text_styles.dart';
import '../../core/reseau/decouverte.dart';
import '../../core/reseau/protocole_poste.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_text_field.dart';

/// « Connecter ce PC comme poste vendeur » : trouve le PC admin sur le
/// réseau, puis demande le code affiché dans ses Paramètres.
class ConnexionPosteDialog extends ConsumerStatefulWidget {
  const ConnexionPosteDialog({super.key});

  @override
  ConsumerState<ConnexionPosteDialog> createState() =>
      _ConnexionPosteDialogState();
}

class _ConnexionPosteDialogState extends ConsumerState<ConnexionPosteDialog> {
  final _adresse = TextEditingController();
  final _code = TextEditingController();
  bool _recherche = false;
  bool _connexion = false;
  List<PcAdminTrouve> _trouves = const [];
  String? _erreur;

  @override
  void initState() {
    super.initState();
    _chercher();
  }

  @override
  void dispose() {
    _adresse.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _chercher() async {
    setState(() => _recherche = true);
    final trouves = await Decouverte.chercher();
    if (!mounted) return;
    setState(() {
      _recherche = false;
      _trouves = trouves;
      if (_adresse.text.isEmpty && trouves.length == 1) {
        _adresse.text = trouves.single.adresse;
      }
    });
  }

  Future<void> _connecter() async {
    final adresse = _adresse.text.trim();
    final code = ProtocolePoste.normaliserCode(_code.text);
    if (adresse.isEmpty) {
      setState(() => _erreur = 'Choisissez ou saisissez l\'adresse du PC admin.');
      return;
    }
    if (!ProtocolePoste.codeValide(code)) {
      setState(() => _erreur = 'Le code comporte 16 caractères. Il s\'affiche '
          'sur le PC admin : Paramètres › Postes vendeurs.');
      return;
    }
    setState(() {
      _connexion = true;
      _erreur = null;
    });
    final trouve = _trouves.where((t) => t.adresse == adresse).firstOrNull;
    try {
      await ref.read(posteVendeurProvider.notifier).connecter(
            adresse: adresse,
            port: trouve?.port ?? ProtocolePoste.port,
            code: code,
          );
      // Le routeur passe tout seul à l'écran de connexion.
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() {
          _connexion = false;
          _erreur = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Connecter ce PC comme poste vendeur'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Sur le PC admin : ouvrez votre dossier, puis Paramètres › '
                'Postes vendeurs, et activez le multi-postes.',
                style: AppTextStyles.caption,
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: Text(
                        _recherche
                            ? 'Recherche du PC admin...'
                            : _trouves.isEmpty
                                ? 'Aucun PC admin trouvé automatiquement'
                                : 'PC admin trouvé',
                        style: AppTextStyles.bodyBold),
                  ),
                  if (_recherche)
                    const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                  else
                    TextButton.icon(
                      onPressed: _connexion ? null : _chercher,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('Chercher'),
                    ),
                ],
              ),
              for (final t in _trouves)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                      _adresse.text == t.adresse
                          ? Icons.radio_button_checked
                          : Icons.radio_button_off,
                      color: AppColors.primary),
                  title: Text(t.nom),
                  subtitle: Text(t.adresse),
                  onTap: () => setState(() => _adresse.text = t.adresse),
                ),
              const SizedBox(height: 10),
              AppTextField(
                label: 'Adresse du PC admin',
                controller: _adresse,
                hint: 'Ex: 192.168.1.10',
              ),
              const SizedBox(height: 14),
              AppTextField(
                label: 'Code de connexion',
                controller: _code,
                hint: 'XXXX-XXXX-XXXX-XXXX',
              ),
              if (_erreur != null) ...[
                const SizedBox(height: 14),
                Text(_erreur!, style: const TextStyle(color: AppColors.danger)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _connexion ? null : () => Navigator.of(context).pop(),
          child: const Text('Annuler'),
        ),
        AppButton(
          label: 'Connecter',
          icon: Icons.link_rounded,
          isLoading: _connexion,
          onPressed: _connecter,
        ),
      ],
    );
  }
}

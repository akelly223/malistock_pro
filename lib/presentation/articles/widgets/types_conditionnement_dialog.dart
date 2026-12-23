import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers/repository_providers.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_text_styles.dart';
import '../../../domain/entities/conditionnement.dart';
import '../providers/article_provider.dart';

/// Ouvre la gestion du catalogue des conditionnements.
Future<void> ouvrirTypesConditionnement(BuildContext context) =>
    showDialog<void>(
      context: context,
      builder: (_) => const TypesConditionnementDialog(),
    );

/// Catalogue des conditionnements de la boutique : on crée ici « Carton »,
/// « Ballot de 25 »… une seule fois, puis on les choisit dans chaque fiche
/// article (où l'on indique le prix du lot).
class TypesConditionnementDialog extends ConsumerStatefulWidget {
  const TypesConditionnementDialog({super.key});

  @override
  ConsumerState<TypesConditionnementDialog> createState() =>
      _TypesConditionnementDialogState();
}

class _TypesConditionnementDialogState
    extends ConsumerState<TypesConditionnementDialog> {
  final _libelle = TextEditingController();
  final _quantite = TextEditingController();
  final _focusLibelle = FocusNode();
  int? _enEdition;
  String? _erreur;
  bool _enCours = false;

  @override
  void dispose() {
    _libelle.dispose();
    _quantite.dispose();
    _focusLibelle.dispose();
    super.dispose();
  }

  void _vider() {
    _libelle.clear();
    _quantite.clear();
    setState(() {
      _enEdition = null;
      _erreur = null;
    });
  }

  void _modifier(TypeConditionnement t) {
    _libelle.text = t.libelle;
    _quantite.text = t.quantite == null ? '' : formaterQuantite(t.quantite!);
    setState(() {
      _enEdition = t.id;
      _erreur = null;
    });
    _focusLibelle.requestFocus();
  }

  Future<void> _enregistrer() async {
    final texteQte = _quantite.text.trim().replaceAll(',', '.');
    final quantite = texteQte.isEmpty ? null : double.tryParse(texteQte);
    if (texteQte.isNotEmpty && quantite == null) {
      setState(() => _erreur = 'Contenance invalide.');
      return;
    }
    setState(() => _enCours = true);
    try {
      await ref.read(articleRepositoryProvider).enregistrerTypeConditionnement(
          _libelle.text,
          quantite: quantite,
          id: _enEdition);
      ref.invalidate(typesConditionnementProvider);
      _vider();
      _focusLibelle.requestFocus();
    } catch (e) {
      setState(() => _erreur = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _enCours = false);
    }
  }

  Future<void> _supprimer(TypeConditionnement t) async {
    await ref
        .read(articleRepositoryProvider)
        .supprimerTypeConditionnement(t.id);
    if (_enEdition == t.id) _vider();
    ref.invalidate(typesConditionnementProvider);
  }

  @override
  Widget build(BuildContext context) {
    final types = ref.watch(typesConditionnementProvider);
    return AlertDialog(
      title: const Text('Conditionnements'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Créez ici les lots que vous vendez en gros (Carton, Ballot, '
              'Sac…). Ils sont ensuite proposés dans chaque fiche article, '
              'où vous indiquez le prix du lot.',
              style: AppTextStyles.caption,
            ),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _libelle,
                    focusNode: _focusLibelle,
                    autofocus: true,
                    decoration: const InputDecoration(
                        labelText: 'Nom (ex. Carton)', isDense: true),
                    onSubmitted: (_) => _enregistrer(),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _quantite,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))
                    ],
                    decoration: const InputDecoration(
                        labelText: 'Contient (option)',
                        hintText: 'ex. 50',
                        isDense: true),
                    onSubmitted: (_) => _enregistrer(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _enCours ? null : _enregistrer,
                  icon: Icon(
                      _enEdition == null
                          ? Icons.add_rounded
                          : Icons.check_rounded,
                      size: 18),
                  label: Text(_enEdition == null ? 'Créer' : 'Modifier'),
                ),
                if (_enEdition != null)
                  IconButton(
                    tooltip: 'Annuler la modification',
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: _vider,
                  ),
              ],
            ),
            if (_erreur != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(_erreur!,
                    style: AppTextStyles.caption
                        .copyWith(color: AppColors.danger)),
              ),
            const SizedBox(height: 14),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 340),
              child: types.when(
                loading: () => const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (e, _) => Text('Erreur : $e'),
                data: (liste) => liste.isEmpty
                    ? Text('Aucun conditionnement pour l\'instant.',
                        style: AppTextStyles.caption)
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: liste.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final t = liste[i];
                          return ListTile(
                            dense: true,
                            leading: const Icon(Icons.inventory_2_outlined,
                                size: 20),
                            title: Text(t.libelle),
                            subtitle: t.quantite == null
                                ? null
                                : Text('Contient '
                                    '${formaterQuantite(t.quantite!)} unités'),
                            selected: t.id == _enEdition,
                            onTap: () => _modifier(t),
                            trailing: IconButton(
                              tooltip: 'Retirer de la liste',
                              icon: const Icon(Icons.delete_outline_rounded,
                                  color: AppColors.danger, size: 18),
                              onPressed: () => _supprimer(t),
                            ),
                          );
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Fermer'),
        ),
      ],
    );
  }
}

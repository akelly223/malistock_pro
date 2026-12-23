import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_text_styles.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../domain/entities/conditionnement.dart';
import '../providers/article_provider.dart';
import 'types_conditionnement_dialog.dart';

/// Fiche article : unité de base (Pièce, Ramette…) et lots vendus en gros
/// (Carton de 50 à 3 250 F…), comme les conditionnements de Sage.
///
/// Chaque modification remonte par [onChanged]. Les lignes entièrement
/// vides sont ignorées ; une ligne incomplète est refusée à
/// l'enregistrement par le repository, avec un message clair.
class ConditionnementsEditor extends ConsumerStatefulWidget {
  final ConditionnementsArticle initial;
  final ValueChanged<ConditionnementsArticle> onChanged;
  final bool readOnly;

  /// Prix de vente à l'unité saisi dans la fiche, pour afficher l'économie
  /// faite en achetant par lot.
  final double? prixUnite;

  const ConditionnementsEditor({
    super.key,
    required this.initial,
    required this.onChanged,
    this.readOnly = false,
    this.prixUnite,
  });

  @override
  ConsumerState<ConditionnementsEditor> createState() =>
      _ConditionnementsEditorState();
}

class _Ligne {
  final libelle = TextEditingController();
  final quantite = TextEditingController();
  final prix = TextEditingController();
  final codeBarres = TextEditingController();

  _Ligne([Conditionnement? c]) {
    if (c == null) return;
    libelle.text = c.libelle;
    quantite.text = formaterQuantite(c.quantite);
    prix.text = c.prixVente.toStringAsFixed(0);
    codeBarres.text = c.codeBarres ?? '';
  }

  bool get estVide =>
      libelle.text.trim().isEmpty &&
      quantite.text.trim().isEmpty &&
      prix.text.trim().isEmpty &&
      codeBarres.text.trim().isEmpty;

  Conditionnement get valeur => Conditionnement(
        libelle: libelle.text.trim(),
        quantite: double.tryParse(quantite.text.replaceAll(',', '.')) ?? 0,
        prixVente: double.tryParse(prix.text.replaceAll(' ', '')) ?? 0,
        codeBarres:
            codeBarres.text.trim().isEmpty ? null : codeBarres.text.trim(),
      );

  void dispose() {
    libelle.dispose();
    quantite.dispose();
    prix.dispose();
    codeBarres.dispose();
  }
}

class _ConditionnementsEditorState
    extends ConsumerState<ConditionnementsEditor> {
  late final _unite = TextEditingController(text: widget.initial.unite);
  late final List<_Ligne> _lignes = [
    for (final c in widget.initial.liste) _Ligne(c),
  ];

  @override
  void dispose() {
    _unite.dispose();
    for (final l in _lignes) {
      l.dispose();
    }
    super.dispose();
  }

  String get _uniteSaisie =>
      _unite.text.trim().isEmpty ? uniteParDefaut : _unite.text.trim();

  void _signaler() {
    setState(() {});
    widget.onChanged(ConditionnementsArticle(
      unite: _uniteSaisie,
      liste: [
        for (final l in _lignes)
          if (!l.estVide) l.valeur
      ],
    ));
  }

  void _ajouter() {
    setState(() => _lignes.add(_Ligne()));
  }

  void _retirer(int i) {
    _lignes.removeAt(i).dispose();
    _signaler();
  }

  @override
  Widget build(BuildContext context) {
    final ro = widget.readOnly;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Vente au détail et en gros', style: AppTextStyles.bodyBold),
          const SizedBox(height: 4),
          Text(
            'Le stock est compté en « $_uniteSaisie ». Ajoutez les lots vendus '
            'en gros (carton, paquet…) avec leur propre prix : à la vente, '
            'on choisit « Carton » et le stock baisse du bon nombre de '
            '« $_uniteSaisie ».',
            style: AppTextStyles.caption,
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: 260,
            child: _Suggestions(
              controller: _unite,
              suggestions: unitesSuggerees,
              label: 'Unité de base (stock)',
              enabled: !ro,
              onChanged: (_) => _signaler(),
            ),
          ),
          if (_lignes.isNotEmpty) ...[
            const SizedBox(height: 14),
            for (var i = 0; i < _lignes.length; i++) ...[
              _ligne(i),
              const SizedBox(height: 8),
            ],
          ],
          if (!ro) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: _ajouter,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text(
                      'Ajouter un conditionnement (carton, paquet…)'),
                ),
                TextButton.icon(
                  onPressed: () => ouvrirTypesConditionnement(context),
                  icon: const Icon(Icons.tune_rounded, size: 18),
                  label: const Text('Créer / gérer les conditionnements'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _ligne(int i) {
    final l = _lignes[i];
    final c = l.valeur;
    final ro = widget.readOnly;
    final prixUnite = widget.prixUnite;
    String? aide;
    if (c.quantite > 0 && c.prixVente > 0) {
      aide = 'soit ${CurrencyFormatter.format(c.prixUnitaire)} '
          'le/la $_uniteSaisie';
      if (prixUnite != null && prixUnite > c.prixUnitaire + 0.01) {
        aide += ' (au lieu de ${CurrencyFormatter.format(prixUnite)})';
      }
    }
    final nombres = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];
    final catalogue = ref.watch(typesConditionnementProvider).valueOrNull ??
        [
          for (var j = 0; j < conditionnementsSuggeres.length; j++)
            TypeConditionnement(
                id: -1 - j, libelle: conditionnementsSuggeres[j]),
        ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 3,
              child: _Suggestions(
                controller: l.libelle,
                suggestions: [for (final t in catalogue) t.libelle],
                label: 'Conditionnement',
                enabled: !ro,
                onChanged: (_) => _signaler(),
                onSelected: (nom) {
                  // Contenance habituelle du catalogue, si rien n'est saisi.
                  final type =
                      catalogue.where((t) => t.libelle == nom).firstOrNull;
                  if (type?.quantite != null &&
                      l.quantite.text.trim().isEmpty) {
                    l.quantite.text = formaterQuantite(type!.quantite!);
                  }
                  _signaler();
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: _champ(l.quantite, 'Contient ($_uniteSaisie)',
                  enabled: !ro, formatters: nombres),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: _champ(l.prix, 'Prix du lot (FCFA)',
                  enabled: !ro, formatters: nombres),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 3,
              child: _champ(l.codeBarres, 'Code-barres du lot (option)',
                  enabled: !ro),
            ),
            if (!ro)
              IconButton(
                tooltip: 'Retirer ce conditionnement',
                icon: const Icon(Icons.close_rounded,
                    color: AppColors.danger, size: 18),
                onPressed: () => _retirer(i),
              ),
          ],
        ),
        if (aide != null)
          Padding(
            padding: const EdgeInsets.only(top: 2, left: 4),
            child: Text(aide, style: AppTextStyles.caption),
          ),
      ],
    );
  }

  Widget _champ(TextEditingController ctrl, String label,
          {required bool enabled, List<TextInputFormatter>? formatters}) =>
      TextField(
        controller: ctrl,
        enabled: enabled,
        inputFormatters: formatters,
        style: const TextStyle(fontSize: 13.5),
        decoration: InputDecoration(labelText: label, isDense: true),
        onChanged: (_) => _signaler(),
      );
}

/// Champ texte libre avec des suggestions (Carton, Paquet…).
class _Suggestions extends StatefulWidget {
  final TextEditingController controller;
  final List<String> suggestions;
  final String label;
  final bool enabled;
  final ValueChanged<String> onChanged;
  final ValueChanged<String>? onSelected;

  const _Suggestions({
    required this.controller,
    required this.suggestions,
    required this.label,
    required this.enabled,
    required this.onChanged,
    this.onSelected,
  });

  @override
  State<_Suggestions> createState() => _SuggestionsState();
}

class _SuggestionsState extends State<_Suggestions> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<String>(
      textEditingController: widget.controller,
      focusNode: _focus,
      optionsBuilder: (v) {
        final q = v.text.trim().toLowerCase();
        return widget.suggestions.where((s) => s.toLowerCase().startsWith(q));
      },
      onSelected: widget.onSelected ?? widget.onChanged,
      fieldViewBuilder: (context, ctrl, focus, _) => TextField(
        controller: ctrl,
        focusNode: focus,
        enabled: widget.enabled,
        style: const TextStyle(fontSize: 13.5),
        decoration: InputDecoration(labelText: widget.label, isDense: true),
        onChanged: widget.onChanged,
      ),
      optionsViewBuilder: (context, onSelected, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          elevation: 4,
          borderRadius: BorderRadius.circular(6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220, maxWidth: 220),
            child: ListView(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              children: [
                for (final o in options)
                  InkWell(
                    onTap: () => onSelected(o),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      child: Text(o),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme/app_colors.dart';
import '../utils/recherche_texte.dart';

/// Un tiers proposé par [TiersSearchField] (client ou fournisseur).
class TiersOption {
  final int id;
  final String nom;

  /// Information secondaire affichée sous le nom (téléphone…), aussi
  /// utilisée par la recherche.
  final String? telephone;

  const TiersOption({required this.id, required this.nom, this.telephone});
}

/// Choix d'un client / fournisseur par saisie, comme dans Sage : on tape
/// quelques lettres (« abs ») et la liste se réduit aux tiers qui
/// correspondent (« Amadou B Sylla »). Voir [rangTiers].
///
/// Clavier : ↑ ↓ pour parcourir, Entrée pour choisir, Échap pour annuler.
/// Champ vidé puis quitté = aucun tiers (si [libelleAucun] est fourni).
class TiersSearchField extends StatefulWidget {
  final List<TiersOption> options;
  final int? selectedId;

  /// Nom à afficher quand [selectedId] n'est pas (encore) dans [options].
  final String? selectedNom;
  final String label;
  final IconData icon;

  /// Libellé du choix « aucun tiers » (ex. « Vente comptoir »). Null : un
  /// tiers est obligatoire.
  final String? libelleAucun;
  final bool readOnly;
  final ValueChanged<TiersOption?> onChanged;

  /// Nombre maximum de propositions affichées.
  static const maxPropositions = 50;

  const TiersSearchField({
    super.key,
    required this.options,
    required this.selectedId,
    required this.label,
    required this.onChanged,
    this.selectedNom,
    this.icon = Icons.person_outline,
    this.libelleAucun,
    this.readOnly = false,
  });

  /// Tiers correspondant à [saisie], les plus pertinents d'abord (ordre
  /// alphabétique à pertinence égale).
  static List<TiersOption> filtrer(List<TiersOption> options, String saisie) {
    final trouves = <(int, TiersOption)>[];
    for (final o in options) {
      final rang = rangTiers(saisie, nom: o.nom, telephone: o.telephone);
      if (rang != null) trouves.add((rang, o));
    }
    trouves.sort((a, b) {
      final r = a.$1.compareTo(b.$1);
      return r != 0
          ? r
          : a.$2.nom.toLowerCase().compareTo(b.$2.nom.toLowerCase());
    });
    return [for (final t in trouves) t.$2];
  }

  @override
  State<TiersSearchField> createState() => _TiersSearchFieldState();
}

/// Option « aucun tiers » (id factice).
const _aucun = TiersOption(id: -1, nom: '');

class _TiersSearchFieldState extends State<TiersSearchField> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();

  /// Vrai entre un choix dans la liste et la perte de focus qui suit : le
  /// parent n'a pas encore reconstruit le champ avec le nouveau tiers.
  bool _vientDeChoisir = false;

  String get _nomSelectionne {
    final id = widget.selectedId;
    if (id == null) return '';
    for (final o in widget.options) {
      if (o.id == id) return o.nom;
    }
    return widget.selectedNom ?? '';
  }

  @override
  void initState() {
    super.initState();
    _controller.text = _nomSelectionne;
    _focusNode.addListener(_surChangementFocus);
  }

  @override
  void didUpdateWidget(TiersSearchField old) {
    super.didUpdateWidget(old);
    // Tiers changé de l'extérieur (chargement d'une pièce) : on l'affiche,
    // sauf pendant la saisie.
    if (!_focusNode.hasFocus && _controller.text != _nomSelectionne) {
      _controller.text = _nomSelectionne;
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_surChangementFocus);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _surChangementFocus() {
    if (_focusNode.hasFocus) {
      // Tout sélectionner : la frappe remplace le nom affiché.
      _controller.selection =
          TextSelection(baseOffset: 0, extentOffset: _controller.text.length);
      return;
    }
    if (_vientDeChoisir) {
      _vientDeChoisir = false;
      return;
    }
    // Sortie du champ : vidé = aucun tiers ; sinon on revient au tiers
    // choisi (une saisie non validée ne change rien).
    if (_controller.text.trim().isEmpty &&
        widget.libelleAucun != null &&
        widget.selectedId != null) {
      widget.onChanged(null);
      return;
    }
    _controller.text = _nomSelectionne;
  }

  Iterable<TiersOption> _proposer(TextEditingValue valeur) {
    final saisie = valeur.text;
    // Champ vide ou montrant le tiers choisi : toute la liste, comme une
    // liste déroulante.
    final tout = saisie.trim().isEmpty || saisie == _nomSelectionne;
    final trouves = tout
        ? ([...widget.options]
          ..sort((a, b) => a.nom.toLowerCase().compareTo(b.nom.toLowerCase())))
        : TiersSearchField.filtrer(widget.options, saisie);
    return [
      if (tout && widget.libelleAucun != null) _aucun,
      ...trouves.take(TiersSearchField.maxPropositions),
    ];
  }

  void _choisir(TiersOption o) {
    final choisi = identical(o, _aucun) ? null : o;
    _controller.text = choisi?.nom ?? '';
    widget.onChanged(choisi);
    _vientDeChoisir = true;
    _focusNode.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<TiersOption>(
      textEditingController: _controller,
      focusNode: _focusNode,
      displayStringForOption: (o) => o.nom,
      optionsBuilder: _proposer,
      onSelected: _choisir,
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () {
              controller.text = _nomSelectionne;
              focusNode.unfocus();
            },
          },
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            readOnly: widget.readOnly,
            style: const TextStyle(fontSize: 13.5),
            decoration: InputDecoration(
              labelText: widget.label,
              hintText: widget.libelleAucun ?? 'Tapez un nom…',
              floatingLabelBehavior: FloatingLabelBehavior.always,
              prefixIcon: Icon(widget.icon, size: 18),
              prefixIconConstraints:
                  const BoxConstraints(minWidth: 34, minHeight: 30),
              suffixIcon: const Icon(Icons.search_rounded, size: 18),
              suffixIconConstraints:
                  const BoxConstraints(minWidth: 30, minHeight: 30),
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
            ),
            onSubmitted: (_) => onFieldSubmitted(),
          ),
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 6,
            borderRadius: BorderRadius.circular(6),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 300, maxWidth: 420),
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 4),
                shrinkWrap: true,
                itemCount: options.length,
                itemBuilder: (context, index) {
                  final o = options.elementAt(index);
                  final surligne =
                      AutocompleteHighlightedOption.of(context) == index;
                  if (surligne) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (context.mounted) {
                        Scrollable.ensureVisible(context, alignment: 0.5);
                      }
                    });
                  }
                  return InkWell(
                    onTap: () => onSelected(o),
                    child: Container(
                      color: surligne ? AppColors.primaryLight : null,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      child: identical(o, _aucun)
                          ? Text('— ${widget.libelleAucun} —',
                              style: const TextStyle(
                                  fontSize: 13.5,
                                  color: AppColors.textSecondary))
                          : Row(
                              children: [
                                Expanded(
                                  child: Text(o.nom,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600)),
                                ),
                                if (o.telephone?.isNotEmpty == true) ...[
                                  const SizedBox(width: 12),
                                  Text(o.telephone!,
                                      style: const TextStyle(
                                          fontSize: 12,
                                          color: AppColors.textSecondary)),
                                ],
                              ],
                            ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

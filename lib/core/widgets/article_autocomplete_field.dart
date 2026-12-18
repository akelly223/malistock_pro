import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/providers/repository_providers.dart';
import '../../app/theme/app_colors.dart';
import '../../domain/entities/article.dart';
import '../utils/barcode_utils.dart';

/// Champ de saisie avec suggestion automatique d'articles.
///
/// Implémente l'exigence du cahier des charges : taper "ri" doit
/// proposer "Riz local", "Riz parfumé", "Riz Gambiaka", etc.
/// Un debounce de 250ms évite de lancer une requête à chaque frappe.
///
/// IMPORTANT (fix clic non fonctionnel) : la fermeture de la liste de
/// suggestions est pilotée par [TapRegion], pas par les listeners de
/// focus. Fermer sur perte de focus retire l'OverlayEntry de l'arbre
/// avant que le tap sur un item ne soit résolu (le focus est perdu
/// dès le pointer-down, avant le pointer-up qui déclenche onTap),
/// donc le clic n'atteint jamais le ListTile. TapRegion résout cette
/// course en testant la position réelle du clic plutôt que le focus.
///
/// SCAN DOUCHETTE : une douchette USB tape le code-barres/ISBN puis
/// Entrée. Sur Entrée, le texte est résolu par [onScan] (par défaut
/// `ArticleRepository.trouverParScan`) : article trouvé → sélectionné
/// directement ; code-barres inconnu → création rapide proposée (si
/// [onCreateArticle] est fourni) avec l'ISBN pré-rempli.
class ArticleAutocompleteField extends ConsumerStatefulWidget {
  final String label;
  final Future<List<ArticleEntity>> Function(String query) onSearch;
  final void Function(ArticleEntity article) onSelected;
  final String? initialText;

  /// Active la création rapide d'article intégrée : quand fourni, un
  /// item "Créer l'article" apparaît en bas de la liste de suggestions
  /// (ou seul, si aucun article ne correspond). L'implémentation
  /// (ouverture du dialog, sauvegarde) reste entièrement à la charge
  /// de l'appelant — ce widget ne fait qu'exposer le point d'entrée,
  /// pour rester réutilisable partout (achats, ventes, devis...) sans
  /// dupliquer la logique de création.
  final Future<ArticleEntity?> Function(
      BuildContext context, String texteSaisi)? onCreateArticle;

  /// Résolution exacte d'un scan / d'un code tapé puis Entrée. Null :
  /// utilise `articleRepositoryProvider.trouverParScan`.
  final Future<ArticleEntity?> Function(String saisie)? onScan;

  /// Appelé à la place de [onSelected] quand l'article vient d'un scan
  /// (Entrée sur un code exact) — permet par ex. de cumuler la quantité
  /// d'une ligne existante au lieu d'en ajouter une nouvelle.
  final void Function(ArticleEntity article)? onScanSelected;

  /// Donne le focus au champ à l'ouverture de l'écran, pour pouvoir
  /// scanner immédiatement.
  final bool autofocus;

  const ArticleAutocompleteField({
    super.key,
    required this.label,
    required this.onSearch,
    required this.onSelected,
    this.initialText,
    this.onCreateArticle,
    this.onScan,
    this.onScanSelected,
    this.autofocus = false,
  });

  @override
  ConsumerState<ArticleAutocompleteField> createState() =>
      _ArticleAutocompleteFieldState();
}

class _ArticleAutocompleteFieldState
    extends ConsumerState<ArticleAutocompleteField> {
  late final TextEditingController _controller;
  final _layerLink = LayerLink();
  final _fieldKey = GlobalKey();
  OverlayEntry? _overlayEntry;
  Timer? _debounce;
  List<ArticleEntity> _suggestions = [];
  String _currentQuery = '';
  final _focusNode = FocusNode();

  /// Retour visuel bref après un scan : true = trouvé, false = inconnu.
  bool? _retourScan;
  Timer? _retourScanTimer;
  bool _scanEnCours = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _retourScanTimer?.cancel();
    _removeOverlay();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _currentQuery = value.trim();
    if (_currentQuery.length < 2) {
      _removeOverlay();
      return;
    }
    final query = _currentQuery;
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      final results = await widget.onSearch(query);
      // Résultat périmé (champ vidé par un scan/une sélection, ou texte
      // modifié entre-temps) : ne pas rouvrir la liste.
      if (!mounted || _scanEnCours || _controller.text.trim() != query) {
        return;
      }
      _afficherResultats(results);
    });
  }

  void _afficherResultats(List<ArticleEntity> results) {
    setState(() => _suggestions = results);
    // Avec la création rapide activée, on affiche la liste même sans
    // résultat pour proposer "Créer l'article ...".
    if (results.isNotEmpty || widget.onCreateArticle != null) {
      _showOverlay();
    } else {
      _removeOverlay();
    }
  }

  /// Sélection d'un article depuis la liste de suggestions.
  ///
  /// Vide le champ et referme la liste immédiatement (avant l'appel à
  /// onSelected) pour un retour visuel instantané, conformément au
  /// comportement demandé : article ajouté, champ vidé, suggestions
  /// fermées.
  void _selectArticle(ArticleEntity article, {bool parScan = false}) {
    _removeOverlay();
    _controller.clear();
    final onScanSelected = widget.onScanSelected;
    if (parScan && onScanSelected != null) {
      onScanSelected(article);
    } else {
      widget.onSelected(article);
    }
    // Redonne le focus au champ pour permettre une saisie immédiate
    // de l'article suivant, sans clic supplémentaire.
    _focusNode.requestFocus();
  }

  /// Entrée (douchette ou clavier) : résolution exacte du code saisi.
  Future<void> _onSubmitted(String value) async {
    final saisie = value.trim();
    if (saisie.isEmpty || _scanEnCours) return;
    _debounce?.cancel();
    _scanEnCours = true;
    try {
      final scan = widget.onScan ??
          ref.read(articleRepositoryProvider).trouverParScan;
      final article = await scan(saisie);
      if (!mounted) return;

      if (article != null) {
        _signalerScan(true);
        _selectArticle(article, parScan: true);
        return;
      }

      if (estCodeBarresProbable(saisie)) {
        _signalerScan(false);
        if (widget.onCreateArticle != null) {
          // La création rapide détecte le code-barres dans le texte saisi
          // et le place dans le champ « Code-barres / ISBN ».
          _currentQuery = saisie;
          _controller.clear();
          await _creerArticle();
        } else {
          _selectionnerTout();
        }
        return;
      }

      // Recherche texte + Entrée : on relance la recherche sur le texte
      // exact du champ (les suggestions affichées peuvent dater d'une
      // frappe précédente). Un seul article → on le prend, plusieurs →
      // on affiche la liste.
      final results = await widget.onSearch(saisie);
      if (!mounted || _controller.text.trim() != saisie) return;
      if (results.length == 1) {
        _selectArticle(results.first);
        return;
      }
      _currentQuery = saisie;
      _afficherResultats(results);
      if (results.isEmpty) {
        _signalerScan(false);
        _selectionnerTout();
      } else {
        _focusNode.requestFocus();
      }
    } finally {
      _scanEnCours = false;
    }
  }

  /// Sélectionne le texte pour qu'un nouveau scan le remplace.
  void _selectionnerTout() {
    _controller.selection =
        TextSelection(baseOffset: 0, extentOffset: _controller.text.length);
    _focusNode.requestFocus();
  }

  void _signalerScan(bool trouve) {
    if (!trouve) SystemSound.play(SystemSoundType.alert);
    _retourScanTimer?.cancel();
    setState(() => _retourScan = trouve);
    _retourScanTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted) setState(() => _retourScan = null);
    });
  }

  /// Ouvre la création rapide (déléguée à l'appelant via
  /// [ArticleAutocompleteField.onCreateArticle]) sans jamais quitter
  /// le document en cours. L'article créé est ajouté immédiatement,
  /// exactement comme une sélection normale.
  Future<void> _creerArticle() async {
    final texteSaisi = _currentQuery;
    _removeOverlay();
    final nouvelArticle = await widget.onCreateArticle!(context, texteSaisi);
    if (!mounted) return;
    if (nouvelArticle != null) {
      _selectArticle(nouvelArticle);
    } else {
      // Création annulée : on redonne simplement la main au champ.
      _focusNode.requestFocus();
    }
  }

  void _showOverlay() {
    _removeOverlay();
    final renderBox =
        _fieldKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final size = renderBox.size;
    // La liste profite de la place libre sous le champ.
    final basDuChamp = renderBox.localToGlobal(Offset(0, size.height)).dy;
    final hauteurMax = (MediaQuery.sizeOf(context).height - basDuChamp - 16)
        .clamp(180.0, 480.0);

    _overlayEntry = OverlayEntry(
      builder: (overlayContext) {
        return Positioned(
          width: size.width,
          child: CompositedTransformFollower(
            link: _layerLink,
            showWhenUnlinked: false,
            offset: Offset(0, size.height + 4),
            // TapRegion : ferme la liste uniquement si le clic tombe
            // hors de cette zone ET hors du champ de texte associé
            // (groupId partagé). C'est ce qui remplace le listener de
            // focus défaillant.
            child: TapRegion(
              groupId: _fieldKey,
              onTapOutside: (_) => _removeOverlay(),
              child: Material(
                elevation: 4,
                borderRadius: BorderRadius.circular(10),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: hauteurMax),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_suggestions.isNotEmpty)
                        Flexible(
                          child: ListView.separated(
                            shrinkWrap: true,
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            itemCount: _suggestions.length,
                            separatorBuilder: (_, __) => const Divider(
                                height: 1, color: AppColors.border),
                            itemBuilder: (context, index) => _SuggestionTile(
                              article: _suggestions[index],
                              onTap: () => _selectArticle(_suggestions[index]),
                            ),
                          ),
                        ),
                      // Toujours visible, même sous une longue liste.
                      if (widget.onCreateArticle != null) ...[
                        if (_suggestions.isNotEmpty)
                          const Divider(height: 1, color: AppColors.border),
                        _CreerArticleTile(
                          texteSaisi: _currentQuery,
                          aDesSuggestions: _suggestions.isNotEmpty,
                          onTap: _creerArticle,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    Overlay.of(context).insert(_overlayEntry!);
  }

  void _removeOverlay() {
    _overlayEntry?.remove();
    _overlayEntry = null;
  }

  Color? get _couleurRetourScan => switch (_retourScan) {
        true => AppColors.success,
        false => AppColors.danger,
        null => null,
      };

  /// Null = bordure du thème ; sinon bordure verte/rouge le temps du
  /// retour de scan.
  InputBorder? get _bordureRetourScan {
    final couleur = _couleurRetourScan;
    if (couleur == null) return null;
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: couleur, width: 2),
    );
  }

  @override
  Widget build(BuildContext context) {
    return TapRegion(
      groupId: _fieldKey,
      onTapOutside: (_) => _removeOverlay(),
      child: CompositedTransformTarget(
        link: _layerLink,
        child: TextField(
          key: _fieldKey,
          controller: _controller,
          focusNode: _focusNode,
          autofocus: widget.autofocus,
          onChanged: _onChanged,
          onSubmitted: _onSubmitted,
          style: const TextStyle(fontSize: 15),
          decoration: InputDecoration(
            labelText: widget.label,
            floatingLabelBehavior: FloatingLabelBehavior.always,
            hintText: 'Rechercher ou scanner (nom, code, ISBN)...',
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            prefixIcon: const Icon(Icons.search, size: 20),
            prefixIconConstraints:
                const BoxConstraints(minWidth: 40, minHeight: 36),
            suffixIconConstraints:
                const BoxConstraints(minWidth: 40, minHeight: 36),
            suffixIcon: Tooltip(
              message: 'Scannez un code-barres / ISBN avec la douchette',
              child: Icon(
                Icons.qr_code_scanner_rounded,
                size: 20,
                color: _couleurRetourScan ?? AppColors.textSecondary,
              ),
            ),
            enabledBorder: _bordureRetourScan,
            focusedBorder: _bordureRetourScan,
          ),
        ),
      ),
    );
  }
}

/// Article proposé, sur une seule ligne pour en voir un maximum.
class _SuggestionTile extends StatelessWidget {
  final ArticleEntity article;
  final VoidCallback onTap;

  const _SuggestionTile({required this.article, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  article.nom,
                  style: const TextStyle(
                      fontWeight: FontWeight.w600, fontSize: 14),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                '${article.code} · Stock: ${article.stockTotal.toStringAsFixed(0)}',
                style: const TextStyle(
                    fontSize: 12.5, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Item de bas de liste ouvrant la création rapide d'article. Le
/// libellé varie selon qu'il existe déjà des suggestions ou non, comme
/// demandé : "Créer l'article "Nom saisi"" quand rien ne correspond,
/// "Nouvel article" quand des suggestions sont déjà affichées.
class _CreerArticleTile extends StatelessWidget {
  final String texteSaisi;
  final bool aDesSuggestions;
  final VoidCallback onTap;

  const _CreerArticleTile({
    required this.texteSaisi,
    required this.aDesSuggestions,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final label = aDesSuggestions
        ? 'Nouvel article'
        : 'Créer l\'article "$texteSaisi"';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              const Icon(Icons.add_circle_outline,
                  size: 18, color: AppColors.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14.5,
                    color: AppColors.primary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

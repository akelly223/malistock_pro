import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_text_styles.dart';
import '../utils/currency_formatter.dart';
import '../../domain/entities/cart_item_input.dart';
import 'designation_editable.dart';

/// Ligne de panier éditable, partagée entre les écrans Devis et
/// Vente pour garantir un comportement strictement identique : champ
/// quantité modifiable au clavier, boutons +/- pour l'incrémenter ou
/// la décrémenter, remise par ligne, et recalcul automatique du total
/// de la ligne à chaque changement.
class CartLineTile extends StatefulWidget {
  final CartItemInput item;
  final void Function(CartItemInput) onChanged;
  final VoidCallback onRemove;

  /// Stock réellement disponible pour cet article dans le magasin
  /// sélectionné. Si renseigné et que la quantité du panier le
  /// dépasse, la ligne s'affiche en alerte (bordure et texte rouges).
  /// Laissé à null pour les devis, où aucune réservation de stock
  /// n'a lieu et où dépasser le stock actuel n'est pas une erreur.
  final double? stockDisponible;

  /// Coût de revient unitaire (CMUP) de l'article. Si renseigné et que le
  /// prix net de la ligne est inférieur, un avertissement « vente à perte »
  /// s'affiche (sans bloquer, comme le contrôle de marge de Sage). Laissé
  /// à null pour les utilisateurs qui ne doivent pas voir les prix d'achat.
  final double? coutRevient;

  const CartLineTile({
    super.key,
    required this.item,
    required this.onChanged,
    required this.onRemove,
    this.stockDisponible,
    this.coutRevient,
  });

  @override
  State<CartLineTile> createState() => _CartLineTileState();
}

class _CartLineTileState extends State<CartLineTile> {
  late TextEditingController _quantiteController;
  late TextEditingController _prixController;
  late TextEditingController _remiseController;
  late FocusNode _quantiteFocusNode;
  late FocusNode _prixFocusNode;
  late FocusNode _remiseFocusNode;

  @override
  void initState() {
    super.initState();
    _quantiteController =
        TextEditingController(text: widget.item.quantite.toStringAsFixed(0));
    _prixController =
        TextEditingController(text: widget.item.prixUnitaire.toStringAsFixed(0));
    _remiseController = TextEditingController(
        text: widget.item.remiseMontant == 0
            ? ''
            : widget.item.remiseMontant.toStringAsFixed(0));
    _quantiteFocusNode =
        _creerFocusNodeSelectionTout(_quantiteController);
    _prixFocusNode = _creerFocusNodeSelectionTout(_prixController);
    _remiseFocusNode = _creerFocusNodeSelectionTout(_remiseController);
  }

  /// Sélectionne tout le contenu du champ à la prise de focus : sans ça,
  /// taper une nouvelle valeur (ex: 100) s'insère à côté de la valeur
  /// existante au lieu de la remplacer, obligeant à corriger au clavier.
  FocusNode _creerFocusNodeSelectionTout(TextEditingController controller) {
    final node = FocusNode();
    node.addListener(() {
      if (node.hasFocus) {
        controller.selection = TextSelection(
          baseOffset: 0,
          extentOffset: controller.text.length,
        );
      }
    });
    return node;
  }

  @override
  void didUpdateWidget(CartLineTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    final quantiteAffichee = double.tryParse(_quantiteController.text);
    if (quantiteAffichee != widget.item.quantite) {
      _quantiteController.text = widget.item.quantite.toStringAsFixed(0);
    }
    final prixAffiche = double.tryParse(_prixController.text);
    if (prixAffiche != widget.item.prixUnitaire) {
      _prixController.text = widget.item.prixUnitaire.toStringAsFixed(0);
    }
  }

  @override
  void dispose() {
    _quantiteController.dispose();
    _prixController.dispose();
    _remiseController.dispose();
    _quantiteFocusNode.dispose();
    _prixFocusNode.dispose();
    _remiseFocusNode.dispose();
    super.dispose();
  }

  double get _prixSaisi =>
      double.tryParse(_prixController.text) ?? widget.item.prixUnitaire;

  void _emettreChangement({double? qte, double? remise, String? nom}) {
    widget.onChanged(CartItemInput(
      articleId: widget.item.articleId,
      // Désignation libre : seul le libellé change, l'article (et donc
      // le stock débité) reste le même.
      articleNom: nom ?? widget.item.articleNom,
      quantite: qte ?? widget.item.quantite,
      prixUnitaire: _prixSaisi,
      remisePourcentage: widget.item.remisePourcentage,
      remiseMontant: remise ?? widget.item.remiseMontant,
    ));
  }

  void _onChampQuantiteModifie(String value) {
    final qte = double.tryParse(value) ?? widget.item.quantite;
    _emettreChangement(qte: qte <= 0 ? 1 : qte);
  }

  void _incrementer() {
    final q = widget.item.quantite + 1;
    _quantiteController.text = q.toStringAsFixed(0);
    _emettreChangement(qte: q);
  }

  void _decrementer() {
    final q = widget.item.quantite - 1;
    if (q <= 0) return;
    _quantiteController.text = q.toStringAsFixed(0);
    _emettreChangement(qte: q);
  }

  void _onChampPrixModifie(String _) => _emettreChangement();

  void _onChampRemiseModifie(String value) {
    _emettreChangement(remise: double.tryParse(value) ?? 0);
  }

  @override
  Widget build(BuildContext context) {
    final stockInsuffisant = widget.stockDisponible != null &&
        widget.item.quantite > widget.stockDisponible!;
    final cout = widget.coutRevient;
    final prixNet = widget.item.quantite > 0
        ? widget.item.totalLigne / widget.item.quantite
        : widget.item.prixUnitaire;
    final venteAPerte = cout != null && cout > 0 && prixNet < cout;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: stockInsuffisant ? AppColors.dangerLight : AppColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: stockInsuffisant ? AppColors.danger : AppColors.border,
          width: stockInsuffisant ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DesignationEditable(
                      nom: widget.item.articleNom,
                      style: AppTextStyles.bodyBold,
                      onChanged: (nom) => _emettreChangement(nom: nom),
                    ),
                    if (widget.stockDisponible != null)
                    Row(
                      children: [
                        if (widget.stockDisponible != null) ...[
                          Icon(
                            Icons.inventory_2_outlined,
                            size: 12,
                            color: stockInsuffisant
                                ? AppColors.danger
                                : AppColors.textSecondary,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            'Stock: ${widget.stockDisponible!.toStringAsFixed(0)}',
                            style: AppTextStyles.caption.copyWith(
                              color: stockInsuffisant
                                  ? AppColors.danger
                                  : AppColors.textSecondary,
                              fontWeight: stockInsuffisant
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              // Bloc quantité : boutons +/- entourant un champ modifiable
              // directement au clavier, les deux modes restent toujours
              // synchronisés entre eux.
              Container(
                decoration: BoxDecoration(
                  border: Border.all(
                      color: stockInsuffisant
                          ? AppColors.danger
                          : AppColors.border),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.remove_rounded, size: 18),
                      onPressed: _decrementer,
                      constraints:
                          const BoxConstraints(minWidth: 32, minHeight: 32),
                      padding: EdgeInsets.zero,
                      tooltip: 'Diminuer la quantité',
                    ),
                    SizedBox(
                      width: 44,
                      child: TextField(
                        controller: _quantiteController,
                        focusNode: _quantiteFocusNode,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: stockInsuffisant ? AppColors.danger : null,
                          fontWeight:
                              stockInsuffisant ? FontWeight.w700 : null,
                        ),
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(vertical: 8),
                        ),
                        onChanged: _onChampQuantiteModifie,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.add_rounded, size: 18),
                      onPressed: _incrementer,
                      constraints:
                          const BoxConstraints(minWidth: 32, minHeight: 32),
                      padding: EdgeInsets.zero,
                      tooltip: 'Augmenter la quantité',
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 110,
                child: TextField(
                  controller: _prixController,
                  focusNode: _prixFocusNode,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  decoration: const InputDecoration(
                    labelText: 'Prix unitaire',
                    isDense: true,
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                  ),
                  onChanged: _onChampPrixModifie,
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 90,
                child: TextField(
                  controller: _remiseController,
                  focusNode: _remiseFocusNode,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  decoration: const InputDecoration(
                    labelText: 'Remise',
                    floatingLabelBehavior: FloatingLabelBehavior.always,
                    isDense: true,
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                  ),
                  onChanged: _onChampRemiseModifie,
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 110,
                // Un gros montant rétrécit au lieu de passer sur 2 lignes.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    CurrencyFormatter.format(widget.item.totalLigne),
                    style: AppTextStyles.bodyBold,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded,
                    color: AppColors.danger, size: 20),
                onPressed: widget.onRemove,
                visualDensity: VisualDensity.compact,
                tooltip: 'Retirer cet article',
              ),
            ],
          ),
          if (stockInsuffisant) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.error_outline,
                    size: 16, color: AppColors.danger),
                const SizedBox(width: 6),
                Text(
                  'Stock insuffisant : ${widget.stockDisponible!.toStringAsFixed(0)} disponible(s) seulement',
                  style: const TextStyle(
                    color: AppColors.danger,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
          if (venteAPerte) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.warning_amber_rounded,
                    size: 16, color: Colors.orange),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Vente à perte : prix inférieur au coût de revient '
                    '(${CurrencyFormatter.format(cout)})',
                    style: const TextStyle(
                      color: Colors.orange,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

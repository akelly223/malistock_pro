import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_text_styles.dart';
import '../utils/currency_formatter.dart';
import '../../domain/entities/conditionnement.dart';
import '../../domain/entities/document_input.dart';

import 'designation_editable.dart';
import '../../presentation/commercial_documents/providers/document_form_notifier.dart';

/// Ligne éditable d'un document commercial V2.
///
/// Affiche quantité, prix HT, remise % et total HT.
/// La TVA n'est plus gérée par ligne mais au niveau du document
/// (cf. [DocumentTotalsFooter]).
class DocumentLigneTile extends StatefulWidget {
  final DocumentLigneFormItem item;
  final int index;
  final ValueChanged<DocumentLigneInput> onChanged;
  final VoidCallback onRemove;

  /// Lecture seule : désignation non modifiable.
  final bool readOnly;

  /// Coût de revient unitaire (CMUP) de l'article. Si le prix net de la
  /// ligne est inférieur, un avertissement « vente à perte » s'affiche
  /// (sans bloquer, comme le contrôle de marge de Sage). Null pour les
  /// utilisateurs qui ne doivent pas voir les prix d'achat, et pour les
  /// pièces où l'alerte n'a pas de sens (avoir, bon de retour).
  final double? coutRevient;

  /// Unité de base et lots (carton…) de l'article : colonne « Unité »
  /// avec le choix du lot vendu. Null = pas encore chargé.
  final ConditionnementsArticle? conditionnements;

  const DocumentLigneTile({
    super.key,
    required this.item,
    required this.index,
    required this.onChanged,
    required this.onRemove,
    this.readOnly = false,
    this.coutRevient,
    this.conditionnements,
  });

  @override
  State<DocumentLigneTile> createState() => _DocumentLigneTileState();
}

class _DocumentLigneTileState extends State<DocumentLigneTile> {
  late TextEditingController _qteCtrl;
  late TextEditingController _prixCtrl;
  late TextEditingController _remiseCtrl;

  DocumentLigneInput get _input => widget.item.input;

  // Quantité et prix affichés dans le lot choisi (2 Carton à 3 250), le
  // modèle les garde en unités de base (100 à 65).
  String get _texteQte => formaterQuantite(_input.quantiteSaisie);
  String get _textePrix => _input.prixSaisi.toStringAsFixed(0);
  String _cleLot(DocumentLigneInput i) =>
      '${i.conditionnement}|${i.facteurConditionnement}';

  @override
  void initState() {
    super.initState();
    _qteCtrl = TextEditingController(text: _texteQte);
    _prixCtrl = TextEditingController(text: _textePrix);
    _remiseCtrl = TextEditingController(
        text: _input.remiseLignePct > 0
            ? _input.remiseLignePct.toStringAsFixed(1)
            : '');
  }

  @override
  void didUpdateWidget(DocumentLigneTile old) {
    super.didUpdateWidget(old);
    // Compare au texte affiché (déjà à jour après une frappe), pas à
    // l'ancienne valeur du modèle : sinon ce setter réécrit le
    // controller à chaque frappe même quand le texte est déjà bon, ce
    // qui désynchronise la connexion clavier native et bloque la
    // saisie après quelques chiffres (cf. cart_line_tile.dart).
    if (_cleLot(old.item.input) != _cleLot(_input)) {
      // Lot changé (Pièce → Carton) : quantité et prix réaffichés.
      _qteCtrl.text = _texteQte;
      _prixCtrl.text = _textePrix;
      return;
    }
    final qteAffichee = double.tryParse(_qteCtrl.text);
    if (qteAffichee == null ||
        (qteAffichee - _input.quantiteSaisie).abs() > 1e-9) {
      _qteCtrl.text = _texteQte;
    }
  }

  @override
  void dispose() {
    _qteCtrl.dispose();
    _prixCtrl.dispose();
    _remiseCtrl.dispose();
    super.dispose();
  }

  void _emit() {
    final lots = double.tryParse(_qteCtrl.text) ?? _input.quantiteSaisie;
    final prixLot = double.tryParse(_prixCtrl.text) ?? _input.prixSaisi;
    final remise = double.tryParse(_remiseCtrl.text) ?? 0;
    widget.onChanged(_input
        .avecSaisie(lots: lots <= 0 ? 1 : lots, prixLot: prixLot)
        .copyWith(remiseLignePct: remise));
  }

  /// Choix du lot dans la colonne « Unité » : null = unité de base.
  void _choisirLot(Conditionnement? lot) {
    final c = widget.conditionnements;
    if (lot == null) {
      widget.onChanged(_input.avecConditionnement(null, 1,
          prixLot: c?.prixUnite ?? _input.prixUnitaireHt));
    } else {
      widget.onChanged(_input.avecConditionnement(lot.libelle, lot.quantite,
          prixLot: lot.prixVente));
    }
  }

  /// Colonne « Unité » : liste des lots si l'article en a, sinon l'unité.
  Widget _unite() {
    final c = widget.conditionnements;
    final style = AppTextStyles.body.copyWith(fontSize: 13);
    final libelleActuel = _input.estParLot
        ? '${_input.conditionnement} '
            '(${formaterQuantite(_input.facteurConditionnement)})'
        : (c?.unite ?? '');
    Widget contenu;
    if (c == null || c.liste.isEmpty || widget.readOnly) {
      contenu = Text(libelleActuel,
          style: style, maxLines: 1, overflow: TextOverflow.ellipsis);
    } else {
      final actuel = _input.estParLot
          ? c.pourFacteur(_input.facteurConditionnement,
              libelle: _input.conditionnement)
          : null;
      contenu = DropdownButtonHideUnderline(
        child: DropdownButton<Conditionnement?>(
          value: actuel,
          isExpanded: true,
          isDense: true,
          style: style.copyWith(color: AppColors.textPrimary),
          // Lot qui n'existe plus dans la fiche article : affiché tel quel.
          hint: Text(libelleActuel, style: style),
          items: [
            DropdownMenuItem<Conditionnement?>(
              value: null,
              child: Text(c.unite, overflow: TextOverflow.ellipsis),
            ),
            for (final lot in c.liste)
              DropdownMenuItem<Conditionnement?>(
                value: lot,
                child:
                    Text(lot.libelleComplet, overflow: TextOverflow.ellipsis),
              ),
          ],
          selectedItemBuilder: (_) => [
            Text(c.unite, overflow: TextOverflow.ellipsis),
            for (final lot in c.liste)
              Text(lot.libelleComplet, overflow: TextOverflow.ellipsis),
          ],
          onChanged: _choisirLot,
        ),
      );
    }
    return SizedBox(
      width: DocumentLignesEntete.largeurUnite,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: contenu,
      ),
    );
  }

  // Grille compacte façon Sage : une ligne fine par article, colonnes
  // alignées sur l'en-tête [DocumentLignesEntete].
  Widget _code() => SizedBox(
        width: DocumentLignesEntete.largeurCode,
        child: Text(
          _input.articleCode,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: AppColors.primary,
          ),
        ),
      );

  Widget _designation() => Expanded(
        // Désignation libre : seul le libellé imprimé change,
        // l'article (et donc le stock débité) reste le même.
        child: DesignationEditable(
          nom: _input.articleNom,
          style: AppTextStyles.body.copyWith(fontSize: 13.5),
          onChanged: widget.readOnly
              ? null
              : (nom) => widget.onChanged(_input.copyWith(articleNom: nom)),
        ),
      );

  List<Widget> _champs() => [
        _ChampNumerique(
          label: 'Qté',
          controller: _qteCtrl,
          width: DocumentLignesEntete.largeurQte,
          onChanged: (_) => _emit(),
        ),
        _ChampNumerique(
          label: 'Prix HT',
          controller: _prixCtrl,
          width: DocumentLignesEntete.largeurPrix,
          onChanged: (_) => _emit(),
        ),
        _ChampNumerique(
          label: 'Remise %',
          controller: _remiseCtrl,
          width: DocumentLignesEntete.largeurRemise,
          onChanged: (_) => _emit(),
        ),
      ];

  Widget _total(double totalHt) => Padding(
        padding: const EdgeInsets.only(right: 6),
        child: Text(
          CurrencyFormatter.format(totalHt),
          style: AppTextStyles.bodyBold.copyWith(fontSize: 13.5),
          textAlign: TextAlign.right,
          maxLines: 1,
        ),
      );

  Widget _boutonRetirer() => SizedBox(
        width: DocumentLignesEntete.largeurRetirer,
        child: IconButton(
          icon: const Icon(Icons.close_rounded,
              color: AppColors.danger, size: 16),
          onPressed: widget.onRemove,
          tooltip: 'Retirer cette ligne',
          constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
          style: IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap),
          padding: EdgeInsets.zero,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final totaux = widget.item.totaux;
    final cout = widget.coutRevient;
    final prixNet = _input.quantite > 0
        ? totaux.totalHt / _input.quantite
        : _input.prixUnitaireHt;
    final venteAPerte = cout != null && cout > 0 && prixNet < cout;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: venteAPerte
            ? Colors.orange.withValues(alpha: 0.08)
            : widget.index.isOdd
                ? AppColors.background
                : AppColors.surface,
        border: const Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, contraintes) => contraintes.maxWidth >= 640
                ? SizedBox(
                    height: DocumentLignesEntete.hauteurLigne,
                    child: Row(
                      children: [
                        _code(),
                        _designation(),
                        _unite(),
                        ..._champs(),
                        SizedBox(
                            width: DocumentLignesEntete.largeurTotal,
                            child: _total(totaux.totalHt)),
                        _boutonRetirer(),
                      ],
                    ),
                  )
                : Column(
                    children: [
                      SizedBox(
                        height: DocumentLignesEntete.hauteurLigne,
                        child: Row(children: [
                          _code(),
                          _designation(),
                          _boutonRetirer(),
                        ]),
                      ),
                      SizedBox(
                        height: DocumentLignesEntete.hauteurLigne,
                        child: Row(children: [
                          _unite(),
                          ..._champs(),
                          Expanded(child: _total(totaux.totalHt)),
                        ]),
                      ),
                    ],
                  ),
          ),
          if (venteAPerte)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(
                'Vente à perte : prix inférieur au coût de revient '
                '(${CurrencyFormatter.format(cout)})',
                style: const TextStyle(
                  color: Colors.orange,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// En-tête de colonnes de la grille des lignes (Réf., Désignation, Qté…),
/// comme la grille de saisie de Sage. Les largeurs sont partagées avec
/// [DocumentLigneTile].
class DocumentLignesEntete extends StatelessWidget {
  static const hauteurLigne = 32.0;
  static const largeurCode = 96.0;
  static const largeurUnite = 116.0;
  static const largeurQte = 64.0;
  static const largeurPrix = 96.0;
  static const largeurRemise = 64.0;
  static const largeurTotal = 112.0;
  static const largeurRetirer = 28.0;

  const DocumentLignesEntete({super.key});

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w700,
      color: AppColors.textSecondary,
    );
    Widget col(String t, double l, {TextAlign a = TextAlign.right}) => SizedBox(
          width: l,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(t, style: style, textAlign: a, maxLines: 1),
          ),
        );
    return LayoutBuilder(
      builder: (context, contraintes) => contraintes.maxWidth < 640
          ? const SizedBox.shrink()
          : Container(
              height: 28,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: const BoxDecoration(
                color: AppColors.primaryLight,
                border: Border(bottom: BorderSide(color: AppColors.border)),
              ),
              child: Row(
                children: [
                  const SizedBox(
                      width: largeurCode, child: Text('Réf.', style: style)),
                  const Expanded(child: Text('Désignation', style: style)),
                  col('Unité', largeurUnite, a: TextAlign.left),
                  col('Qté', largeurQte),
                  col('P.U. HT', largeurPrix),
                  col('Rem. %', largeurRemise),
                  col('Montant HT', largeurTotal),
                  const SizedBox(width: largeurRetirer),
                ],
              ),
            ),
    );
  }
}

class _ChampNumerique extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final double width;
  final ValueChanged<String> onChanged;

  const _ChampNumerique({
    required this.label,
    required this.controller,
    required this.width,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: TextField(
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textAlign: TextAlign.right,
          style: const TextStyle(fontSize: 13.5),
          decoration: InputDecoration(
            // Le libellé sert de repère quand le champ est vide ; les
            // colonnes sont nommées par l'en-tête de la grille.
            labelText: label,
            floatingLabelBehavior: FloatingLabelBehavior.never,
            isDense: true,
            filled: false,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            border: const UnderlineInputBorder(
                borderSide: BorderSide(color: Colors.transparent)),
            enabledBorder: const UnderlineInputBorder(
                borderSide: BorderSide(color: Colors.transparent)),
            focusedBorder: const UnderlineInputBorder(
                borderSide: BorderSide(color: AppColors.primary, width: 1.5)),
          ),
          onChanged: onChanged,
        ),
      ),
    );
  }
}

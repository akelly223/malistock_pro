import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_text_styles.dart';
import '../../domain/entities/article.dart';
import '../../domain/entities/conditionnement.dart';

import '../../domain/entities/document_input.dart';
import '../../presentation/commercial_documents/providers/document_form_notifier.dart';
import 'article_autocomplete_field.dart';
import 'document_ligne_tile.dart';

/// Éditeur de lignes d'un document commercial.
///
/// Intègre la recherche article avec autocomplétion et la liste des
/// lignes déjà saisies, chacune éditable via [DocumentLigneTile].
///
/// [onSearchArticle] — délégué fourni par le FormScreen, qui utilise
/// [ArticleRepository.searchArticles] (évite de coupler ce widget à Riverpod).
class DocumentLinesEditor extends StatelessWidget {
  final List<DocumentLigneFormItem> lignes;
  final Future<List<ArticleEntity>> Function(String query) onSearchArticle;
  final void Function(DocumentLigneInput) onAjouter;

  /// Ajout via scan douchette (cumul de quantité). Null : [onAjouter].
  final void Function(DocumentLigneInput)? onAjouterScan;

  /// Création rapide d'article (ISBN inconnu au scan, ou bouton « Créer
  /// l'article » de la liste de suggestions). Null : désactivée.
  final Future<ArticleEntity?> Function(BuildContext, String)? onCreateArticle;
  final void Function(int index, DocumentLigneInput) onMettreAJour;
  final void Function(int index) onSupprimer;
  final bool readOnly;

  /// Articles récemment vendus, affichés en raccourcis cliquables
  /// au-dessus du champ de recherche. Vide ou omis = rien n'est affiché.
  final List<ArticleEntity> articlesRecents;

  /// Coût de revient (CMUP) par id d'article, pour l'alerte « vente à
  /// perte » de chaque ligne. Vide = aucune alerte.
  final Map<int, double> coutParArticle;

  /// Unité et lots (carton…) par id d'article, pour la colonne « Unité ».
  final Map<int, ConditionnementsArticle> conditionnementsParArticle;

  const DocumentLinesEditor({
    super.key,
    required this.lignes,
    required this.onSearchArticle,
    required this.onAjouter,
    this.onAjouterScan,
    this.onCreateArticle,
    required this.onMettreAJour,
    required this.onSupprimer,
    this.readOnly = false,
    this.articlesRecents = const [],
    this.coutParArticle = const {},
    this.conditionnementsParArticle = const {},
  });

  // TVA maintenant gérée au niveau du document : on force tauxTva = 0.
  // Code-barres d'un carton scanné : la ligne part directement en carton.
  DocumentLigneInput _ligne(ArticleEntity article) {
    final lot = article.conditionnementScanne;
    return DocumentLigneInput(
      articleId: article.id,
      articleCode: article.code,
      articleNom: article.nom,
      quantite: lot?.quantite ?? 1,
      prixUnitaireHt: lot?.prixUnitaire ?? article.prixVente,
      tauxTva: 0,
      conditionnement: lot?.libelle,
      facteurConditionnement: lot?.quantite ?? 1,
    );
  }

  void _ajouterArticle(ArticleEntity article) => onAjouter(_ligne(article));

  void _ajouterArticleScanne(ArticleEntity article) =>
      (onAjouterScan ?? onAjouter)(_ligne(article));

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── En-tête section ────────────────────────────────────────────
        Row(
          children: [
            Text('Articles',
                style: AppTextStyles.bodyBold.copyWith(fontSize: 14.5)),
            const SizedBox(width: 8),
            Text(
              '${lignes.length} ligne${lignes.length != 1 ? 's' : ''}',
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppColors.primary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),

        // ── Champ de recherche article (masqué en lecture seule) ───────
        if (!readOnly) ...[
          ArticleAutocompleteField(
            label: 'Ajouter un article',
            onSearch: onSearchArticle,
            onSelected: _ajouterArticle,
            onScanSelected: _ajouterArticleScanne,
            onCreateArticle: onCreateArticle,
            autofocus: true,
          ),
          if (articlesRecents.isNotEmpty) ...[
            const SizedBox(height: 6),
            _ArticlesRecents(
              articles: articlesRecents,
              onSelected: _ajouterArticle,
            ),
          ],
          const SizedBox(height: 6),
        ],

        // ── Grille des lignes (comme Sage) ─────────────────────────────
        if (lignes.isEmpty)
          _EmptyLines(readOnly: readOnly)
        else
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              children: [
                const DocumentLignesEntete(),
                for (var i = 0; i < lignes.length; i++)
                  DocumentLigneTile(
                    key: ValueKey('ligne-$i-${lignes[i].input.articleId}'),
                    item: lignes[i],
                    index: i,
                    onChanged: (updated) => onMettreAJour(i, updated),
                    onRemove: readOnly ? () {} : () => onSupprimer(i),
                    readOnly: readOnly,
                    coutRevient: coutParArticle[lignes[i].input.articleId],
                    conditionnements:
                        conditionnementsParArticle[lignes[i].input.articleId],
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _EmptyLines extends StatelessWidget {
  final bool readOnly;
  const _EmptyLines({required this.readOnly});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border, style: BorderStyle.solid),
      ),
      child: Center(
        child: Column(
          children: [
            Icon(Icons.receipt_long_outlined,
                size: 28, color: AppColors.textSecondary),
            const SizedBox(height: 12),
            Text(
              readOnly
                  ? 'Aucune ligne dans ce document'
                  : 'Tapez un nom d\'article ci-dessus pour commencer',
              style: AppTextStyles.caption,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

/// Raccourcis vers les articles récemment vendus dans ce magasin : un tap
/// ajoute directement l'article, comme une sélection dans les suggestions.
class _ArticlesRecents extends StatelessWidget {
  final List<ArticleEntity> articles;
  final void Function(ArticleEntity) onSelected;

  const _ArticlesRecents({required this.articles, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    // Une seule rangée (les plus récents) : la place va aux articles de
    // la vente. Les raccourcis qui ne tiennent pas sont masqués.
    return SizedBox(
      height: 32,
      child: Wrap(
        clipBehavior: Clip.hardEdge,
        spacing: 6,
        runSpacing: 32,
        children: articles.map((article) {
          return ActionChip(
            avatar: const Icon(Icons.history_rounded, size: 14),
            label: Text(article.nom, style: const TextStyle(fontSize: 12.5)),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: EdgeInsets.zero,
            onPressed: () => onSelected(article),
          );
        }).toList(),
      ),
    );
  }
}

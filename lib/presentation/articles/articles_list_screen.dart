import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/providers/repository_providers.dart';
import '../../app/providers/session_provider.dart';
import '../../core/permissions/permissions.dart';
import '../../core/services/catalog_export_service.dart';
import '../../core/utils/barcode_utils.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/empty_state.dart';
import '../../domain/entities/article.dart';
import 'providers/article_provider.dart';
import 'widgets/article_card.dart';
import 'widgets/types_conditionnement_dialog.dart';

class ArticlesListScreen extends ConsumerStatefulWidget {
  const ArticlesListScreen({super.key});

  @override
  ConsumerState<ArticlesListScreen> createState() => _ArticlesListScreenState();
}

class _ArticlesListScreenState extends ConsumerState<ArticlesListScreen> {
  bool _isExporting = false;
  final _rechercheController = TextEditingController();

  @override
  void dispose() {
    _rechercheController.dispose();
    super.dispose();
  }

  /// Entrée dans la recherche (douchette) : ouvre directement la fiche de
  /// l'article scanné ; ISBN inconnu → propose de le créer.
  Future<void> _onRechercheValidee(
      String saisie, bool peutGererCatalogue) async {
    final texte = saisie.trim();
    if (texte.isEmpty) return;
    final article =
        await ref.read(articleRepositoryProvider).trouverParScan(texte);
    if (!mounted) return;
    if (article != null) {
      _viderRecherche();
      context.push('/articles/${article.id}/edit');
      return;
    }
    if (!estCodeBarresProbable(texte)) return;
    final code = canoniserCodeBarres(texte)!;
    if (!peutGererCatalogue) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Aucun article avec le code-barres $code.')));
      return;
    }
    final creer = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Code-barres inconnu'),
        content: Text('Aucun article ne correspond au code-barres $code.\n'
            'Voulez-vous créer cet article ?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text("Créer l'article"),
          ),
        ],
      ),
    );
    if (creer == true && mounted) {
      _viderRecherche();
      context.push('/articles/new?codeBarres=$code');
    }
  }

  void _viderRecherche() {
    _rechercheController.clear();
    ref.read(articleSearchQueryProvider.notifier).state = '';
  }

  Future<void> _exporterCsv(List<ArticleEntity> articles) async {
    setState(() => _isExporting = true);
    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Enregistrer la liste des articles',
        fileName: '${CatalogExportService.nomFichierSuggere('articles')}.csv',
        allowedExtensions: ['csv'],
      );
      if (path == null) return;
      final content = await CatalogExportService.articlesCsv(articles);
      await File(path).writeAsString(content, flush: true);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Liste enregistrée : $path')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Erreur export CSV : $e')));
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final articlesAsync = ref.watch(filteredArticlesProvider);
    final utilisateur = ref.watch(sessionProvider);
    final peutGererCatalogue =
        Permissions.peutGererCatalogueArticles(utilisateur);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Articles'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: AppButton(
              label: 'Exporter CSV',
              icon: Icons.file_download_outlined,
              isOutlined: true,
              isLoading: _isExporting,
              onPressed: articlesAsync.valueOrNull == null ||
                      articlesAsync.value!.isEmpty
                  ? null
                  : () => _exporterCsv(articlesAsync.value!),
            ),
          ),
          if (peutGererCatalogue) ...[
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: AppButton(
                label: 'Conditionnements',
                icon: Icons.inventory_2_outlined,
                isOutlined: true,
                onPressed: () => ouvrirTypesConditionnement(context),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: AppButton(
                label: 'Importer',
                icon: Icons.upload_file_rounded,
                isOutlined: true,
                onPressed: () => context.push('/articles/import'),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: AppButton(
                label: 'Nouvel article',
                icon: Icons.add_rounded,
                onPressed: () => context.push('/articles/new'),
              ),
            ),
          ],
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _rechercheController,
              autofocus: true,
              decoration: const InputDecoration(
                hintText:
                    'Rechercher par nom, code ou ISBN (ou scannez le livre)...',
                prefixIcon: Icon(Icons.search),
                suffixIcon: Icon(Icons.qr_code_scanner_rounded),
              ),
              onChanged: (value) =>
                  ref.read(articleSearchQueryProvider.notifier).state = value,
              onSubmitted: (value) =>
                  _onRechercheValidee(value, peutGererCatalogue),
            ),
            const SizedBox(height: 20),
            Expanded(
              child: articlesAsync.when(
                data: (articles) {
                  if (articles.isEmpty) {
                    return const EmptyState(
                      icon: Icons.inventory_2_outlined,
                      message:
                          'Aucun article trouvé.\nAjoutez votre premier article pour commencer.',
                    );
                  }
                  return ListView.separated(
                    itemCount: articles.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final article = articles[index];
                      return ArticleCard(
                        article: article,
                        onTap: () =>
                            context.push('/articles/${article.id}/edit'),
                      );
                    },
                  );
                },
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text('Erreur: $e')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

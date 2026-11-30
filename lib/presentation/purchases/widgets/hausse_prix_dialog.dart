import 'package:flutter/material.dart';

import '../../../core/utils/currency_formatter.dart';
import '../../../domain/entities/article.dart';
import '../../../domain/repositories/article_repository.dart';

/// Un article dont le prix d'achat payé dans l'achat en cours dépasse le
/// prix d'achat précédent.
class HaussePrixLigne {
  final ArticleEntity article;
  final double ancienPrixAchat;
  final double nouveauPrixAchat;

  const HaussePrixLigne({
    required this.article,
    required this.ancienPrixAchat,
    required this.nouveauPrixAchat,
  });

  /// Prix de vente qui conserve le même taux de marge qu'avant la hausse
  /// (PV × nouveau PA / ancien PA), arrondi à l'unité supérieure.
  double get prixVenteSuggere {
    if (ancienPrixAchat <= 0) return article.prixVente;
    return (article.prixVente * nouveauPrixAchat / ancienPrixAchat)
        .ceilToDouble();
  }
}

/// Repère, AVANT l'enregistrement de l'achat, les articles achetés plus
/// cher que la dernière fois. Doit être appelé avant la sauvegarde : après,
/// le prix d'achat de l'article a déjà été recalculé.
Future<List<HaussePrixLigne>> detecterHaussesPrix({
  required ArticleRepository repo,
  required Iterable<({int articleId, double prixAchatUnitaire})> lignes,
}) async {
  final hausses = <HaussePrixLigne>[];
  for (final ligne in lignes) {
    final article = await repo.getArticleById(ligne.articleId);
    if (article == null) continue;
    final reference = article.dernierPrixAchat ?? article.prixAchat;
    if (reference > 0 && ligne.prixAchatUnitaire > reference) {
      hausses.add(HaussePrixLigne(
        article: article,
        ancienPrixAchat: reference,
        nouveauPrixAchat: ligne.prixAchatUnitaire,
      ));
    }
  }
  return hausses;
}

/// Fenêtre « Prix d'achat en hausse » (logique Sage : le prix de vente
/// n'est jamais modifié sans l'accord de l'utilisateur). Propose pour
/// chaque article un nouveau prix de vente gardant la même marge, que
/// l'utilisateur peut cocher, corriger ou ignorer.
class HaussePrixDialog extends StatefulWidget {
  final List<HaussePrixLigne> hausses;
  final ArticleRepository repo;

  const HaussePrixDialog(
      {super.key, required this.hausses, required this.repo});

  /// Affiche la fenêtre. Retourne le nombre de prix de vente modifiés.
  static Future<int> show(
    BuildContext context, {
    required List<HaussePrixLigne> hausses,
    required ArticleRepository repo,
  }) async {
    if (hausses.isEmpty) return 0;
    final n = await showDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (_) => HaussePrixDialog(hausses: hausses, repo: repo),
    );
    return n ?? 0;
  }

  @override
  State<HaussePrixDialog> createState() => _HaussePrixDialogState();
}

class _HaussePrixDialogState extends State<HaussePrixDialog> {
  late final List<bool> _coches;
  late final List<TextEditingController> _controllers;
  bool _enCours = false;

  @override
  void initState() {
    super.initState();
    _coches = List.filled(widget.hausses.length, true);
    _controllers = [
      for (final h in widget.hausses)
        TextEditingController(text: h.prixVenteSuggere.toStringAsFixed(0)),
    ];
  }

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _appliquer() async {
    setState(() => _enCours = true);
    var modifies = 0;
    try {
      for (var i = 0; i < widget.hausses.length; i++) {
        if (!_coches[i]) continue;
        final nouveauPv = double.tryParse(
            _controllers[i].text.replaceAll(' ', '').replaceAll(',', '.'));
        if (nouveauPv == null || nouveauPv <= 0) continue;
        // Relit l'article : son prix d'achat (CMUP) et son stock viennent
        // d'être mis à jour par l'achat.
        final article =
            await widget.repo.getArticleById(widget.hausses[i].article.id);
        if (article == null || article.prixVente == nouveauPv) continue;
        await widget.repo.updateArticle(article.copyWith(prixVente: nouveauPv));
        modifies++;
      }
      if (mounted) Navigator.of(context).pop(modifies);
    } catch (e) {
      if (!mounted) return;
      setState(() => _enCours = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Erreur : $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.trending_up, color: Colors.orange),
          SizedBox(width: 8),
          Text('Prix d\'achat en hausse'),
        ],
      ),
      content: SizedBox(
        width: 760,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Ces articles ont été achetés plus cher que la dernière fois. '
              'Leur prix de vente n\'a pas changé. Cochez ceux dont vous '
              'voulez mettre à jour le prix de vente (le prix proposé garde '
              'la même marge qu\'avant).',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: Table(
                  columnWidths: const {
                    0: FixedColumnWidth(40),
                    1: FlexColumnWidth(3),
                    2: FlexColumnWidth(2),
                    3: FlexColumnWidth(2),
                    4: FlexColumnWidth(2),
                    5: FlexColumnWidth(2),
                  },
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  children: [
                    TableRow(
                      children: [
                        const SizedBox(),
                        for (final t in const [
                          'Article',
                          'Ancien achat',
                          'Nouvel achat',
                          'Vente actuelle',
                          'Nouvelle vente',
                        ])
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text(t,
                                style: theme.textTheme.labelLarge
                                    ?.copyWith(fontWeight: FontWeight.bold)),
                          ),
                      ],
                    ),
                    for (var i = 0; i < widget.hausses.length; i++)
                      _ligne(context, i),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _enCours ? null : () => Navigator.of(context).pop(0),
          child: const Text('Garder les prix actuels'),
        ),
        FilledButton(
          onPressed: _enCours || !_coches.contains(true) ? null : _appliquer,
          child: const Text('Mettre à jour les prix cochés'),
        ),
      ],
    );
  }

  TableRow _ligne(BuildContext context, int i) {
    final h = widget.hausses[i];
    final hausse = (h.nouveauPrixAchat - h.ancienPrixAchat) / h.ancienPrixAchat;
    final venteAPerte = h.article.prixVente < h.nouveauPrixAchat;
    return TableRow(
      children: [
        Checkbox(
          value: _coches[i],
          onChanged:
              _enCours ? null : (v) => setState(() => _coches[i] = v ?? false),
        ),
        Text(h.article.nom, overflow: TextOverflow.ellipsis),
        Text(CurrencyFormatter.formatSansDevise(h.ancienPrixAchat)),
        Text(
          '${CurrencyFormatter.formatSansDevise(h.nouveauPrixAchat)} '
          '(+${(hausse * 100).toStringAsFixed(0)} %)',
          style: const TextStyle(color: Colors.orange),
        ),
        venteAPerte
            ? Tooltip(
                message: 'Vente à perte : le prix de vente actuel est '
                    'inférieur au nouveau prix d\'achat',
                child: Text(
                  CurrencyFormatter.formatSansDevise(h.article.prixVente),
                  style: const TextStyle(
                      color: Colors.red, fontWeight: FontWeight.bold),
                ),
              )
            : Text(CurrencyFormatter.formatSansDevise(h.article.prixVente)),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: TextField(
            controller: _controllers[i],
            enabled: _coches[i] && !_enCours,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              isDense: true,
              border: OutlineInputBorder(),
            ),
          ),
        ),
      ],
    );
  }
}

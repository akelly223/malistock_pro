import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../presentation/alerts/providers/stock_alerts_provider.dart';
import '../../presentation/articles/providers/article_provider.dart';
import '../../presentation/caisse/providers/caisse_provider.dart';
import '../../presentation/clients/providers/client_provider.dart';
import '../../presentation/commercial_documents/providers/commercial_document_providers.dart';
import '../../presentation/dashboard/providers/dashboard_provider.dart';
import '../../presentation/invoices/providers/invoice_provider.dart';
import '../../presentation/quotes/providers/quote_provider.dart';
import '../../presentation/receipts/payment_receipt_detail_screen.dart';
import '../../presentation/receipts/payment_receipts_list_screen.dart';
import '../../presentation/settings/providers/settings_provider.dart';
import '../../presentation/stores/providers/store_provider.dart';
import 'poste_vendeur_provider.dart';
import 'serveur_postes_provider.dart';

/// Widget invisible : recharge les écrans affichés quand un AUTRE PC a
/// modifié des données. `invalidate` ne relance que les listes
/// réellement à l'écran, et garde l'ancien contenu pendant le
/// rechargement (pas de clignotement, aucune saisie touchée).
class RafraichissementReseau extends ConsumerStatefulWidget {
  final Widget child;
  const RafraichissementReseau({super.key, required this.child});

  @override
  ConsumerState<RafraichissementReseau> createState() =>
      _RafraichissementReseauState();
}

class _RafraichissementReseauState
    extends ConsumerState<RafraichissementReseau> {
  StreamSubscription<Set<String>>? _ecoute;
  final Set<String> _tables = {};
  bool _tout = false;
  Timer? _minuteur;

  @override
  void initState() {
    super.initState();
    ref.listenManual(posteVendeurProvider, (_, connexion) {
      _ecoute?.cancel();
      _ecoute = connexion?.modifications.listen(_noter);
    }, fireImmediately: true);
    ref.listenManual(ecrituresPostesProvider, (_, e) => _noter(e.$1));
  }

  @override
  void dispose() {
    _ecoute?.cancel();
    _minuteur?.cancel();
    super.dispose();
  }

  /// Une vente touche six tables : on regroupe, sans jamais repousser
  /// indéfiniment le rafraîchissement.
  void _noter(Set<String> tables) {
    if (tables.isEmpty) _tout = true;
    _tables.addAll(tables);
    _minuteur ??= Timer(const Duration(milliseconds: 500), _rafraichir);
  }

  void _rafraichir() {
    _minuteur = null;
    if (!mounted) return;
    final tables = Set.of(_tables);
    final tout = _tout;
    _tables.clear();
    _tout = false;
    bool touche(Set<String> t) => tout || tables.any(t.contains);

    final ventes = touche(const {
      'commercial_documents', 'document_lines', 'document_payments',
      'invoices', 'invoice_items', 'payments', 'client_debts', //
    });
    final stock = touche(const {
      'articles', 'article_stocks', 'stock_movements', 'categories',
      'article_conditionnements', 'types_conditionnement', //
    });

    if (stock) {
      ref.invalidate(articlesListProvider);
      ref.invalidate(filteredArticlesProvider);
      ref.invalidate(articlesRecentsProvider);
      ref.invalidate(conditionnementsArticleProvider);
      ref.invalidate(typesConditionnementProvider);

      ref.invalidate(stockAlertsProvider);
      ref.invalidate(stockAlertsCountProvider);
    }
    if (ventes) {
      ref.invalidate(facturesV2Provider);
      ref.invalidate(proformasProvider);
      ref.invalidate(bonsCommandeProvider);
      ref.invalidate(preparationsLivraisonProvider);
      ref.invalidate(bonsLivraisonProvider);
      ref.invalidate(bonsRetourProvider);
      ref.invalidate(avoirsProvider);
      ref.invalidate(documentParIdProvider);
      ref.invalidate(documentsEnfantsProvider);
      ref.invalidate(documentsParClientProvider);
      ref.invalidate(invoicesListProvider);
      ref.invalidate(invoiceByIdProvider);
      ref.invalidate(invoicePaymentsProvider);
      ref.invalidate(paymentReceiptsProvider);
      ref.invalidate(paymentReceiptByIdProvider);
    }
    if (ventes || touche(const {'clients'})) {
      ref.invalidate(filteredClientsProvider);
      ref.invalidate(tousClientsProvider);
      ref.invalidate(clientByIdProvider);
      ref.invalidate(clientHistoriqueAchatsProvider);
      ref.invalidate(clientHistoriquePaiementsProvider);
    }
    if (touche(const {'quotes', 'quote_items'})) {
      ref.invalidate(quoteByIdProvider);
    }
    if (touche(const {'caisse_sessions', 'caisse_mouvements'})) {
      ref.invalidate(maCaisseProvider);
      ref.invalidate(caissesDuJourProvider);
      ref.invalidate(caissesOublieesProvider);
    }
    if (ventes || stock) ref.invalidate(dashboardStatsProvider);
    if (touche(const {'app_settings'})) ref.invalidate(appSettingsProvider);
    if (touche(const {'stores'})) ref.invalidate(storesListProvider);
    if (touche(const {'tva_rates'})) ref.invalidate(tvaRatesProvider);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

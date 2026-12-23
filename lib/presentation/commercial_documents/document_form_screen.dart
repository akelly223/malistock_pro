import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_text_styles.dart';
import '../../app/providers/repository_providers.dart';
import '../../app/providers/session_provider.dart';
import '../../app/providers/stock_invalidation.dart';
import '../../core/permissions/permissions.dart';
import '../../core/services/draft_service.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/article_quick_create_dialog.dart';
import '../../core/widgets/document_header_form.dart';
import '../../core/widgets/document_lines_editor.dart';
import '../../core/widgets/document_totals_footer.dart';
import '../../core/widgets/sale_payment_section.dart';
import '../../domain/entities/article.dart';
import '../../domain/entities/document_type.dart';
import '../../domain/entities/document_input.dart';
import '../../core/services/document_printable_mapper.dart';
import '../articles/providers/article_provider.dart';
import '../settings/providers/settings_provider.dart';
import 'documents_list_screen.dart' show routePrefixPourType;
import 'providers/commercial_document_providers.dart';
import 'providers/document_form_notifier.dart';
import 'widgets/choix_type_impression_dialog.dart';
import 'widgets/format_impression_dialog.dart';
import 'widgets/reglement_dialog.dart';
import '../stores/providers/store_provider.dart';

/// Formulaire de création / édition d'un document commercial V2.
///
/// [routePrefix] sert à la navigation post-enregistrement.
/// [documentId] non null = mode édition (lignes rechargées depuis la BD).
class DocumentFormScreen extends ConsumerStatefulWidget {
  final DocumentType type;
  final int? documentId;
  final String routePrefix;

  const DocumentFormScreen({
    super.key,
    required this.type,
    required this.routePrefix,
    this.documentId,
  });

  @override
  ConsumerState<DocumentFormScreen> createState() => _DocumentFormScreenState();
}

class _DocumentFormScreenState extends ConsumerState<DocumentFormScreen> {
  (DocumentType, int?) get _key => (widget.type, widget.documentId);

  late final DraftService _draftService;
  late final String _draftType;
  ProviderSubscription<DocumentFormState>? _subscription;
  Timer? _timerSauvegarde;
  bool _estSoumis = false;
  DocumentFormState? _dernierEtat;

  @override
  void initState() {
    super.initState();
    _draftService = ref.read(draftServiceProvider);
    _draftType = DraftType.pourDocumentType(widget.type);

    if (widget.documentId != null) {
      // Mode édition : charge le document existant
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final doc =
            await ref.read(documentParIdProvider(widget.documentId!).future);
        if (doc == null || !mounted) return;
        final notifier = ref.read(documentFormProvider(_key).notifier);
        notifier.setClient(doc.clientId, doc.clientNom);
        notifier.setStore(doc.storeId);
        notifier.setDate(doc.dateDocument);
        notifier.setRemiseGlobale(doc.remiseGlobalePct);
        notifier.setNotes(doc.notes);
        notifier.setReferenceExterne(doc.referenceExterne);
        notifier.setConditionsReglement(doc.conditionsReglement);
        // Vente validée non comptabilisée : on la modifie en réajustant
        // stock et paiement (voir CommercialDocumentRepository.modifierVente).
        if (doc.estVenteModifiable) {
          notifier.setMontantDejaPaye(doc.montantPaye);
          notifier.setNumeroPiece(doc.numero);
        }

        // Récupérer le taux TVA depuis la première ligne (toutes les lignes
        // partagent le même taux depuis la V3).
        final tvaTaux = doc.lignes.isNotEmpty ? doc.lignes.first.tauxTva : 0.0;
        if (tvaTaux > 0) {
          notifier.setTvaGlobale(tvaTaux);
          notifier.setAppliquerTva(true);
        }

        for (final l in doc.lignes) {
          // On force tauxTva=0 dans le formulaire : la TVA est désormais
          // gérée au niveau du document, pas par ligne.
          notifier.ajouterLigne(DocumentLigneInput(
            articleId: l.articleId,
            articleCode: l.articleCode,
            articleNom: l.articleNom,
            quantite: l.quantite,
            prixUnitaireHt: l.prixUnitaireHt,
            tauxTva: 0,
            remiseLignePct: l.remiseLignePct,
            conditionnement: l.conditionnement,
            facteurConditionnement: l.facteurConditionnement,
          ));
        }
        notifier.terminerChargement();
      });
    } else {
      // Mode création : essaie de charger un brouillon existant
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final notifier = ref.read(documentFormProvider(_key).notifier);
        // Magasin proposé d'office (le premier) : une facture Sage
        // s'enregistre dès le premier article, il lui faut un magasin.
        final stores = await ref.read(storesListProvider.future);
        if (!mounted) return;
        if (ref.read(documentFormProvider(_key)).storeId == null &&
            stores.isNotEmpty) {
          notifier.setStore(stores.first.id);
        }
        // Brouillon d'avant la saisie Sage pour une facture : repris une
        // fois (il devient une vraie facture), puis supprimé.
        final draft = await _draftService.chargerDocument(_draftType);
        if (draft == null || !mounted) return;
        if (draft.clientId != null) {
          notifier.setClient(draft.clientId, draft.clientNom);
        }
        if (draft.storeId != null) notifier.setStore(draft.storeId!);
        if (draft.dateDocument != null) notifier.setDate(draft.dateDocument!);
        notifier.setRemiseGlobale(draft.remiseGlobalePct);
        notifier.setAppliquerTva(draft.appliquerTva);
        notifier.setTvaGlobale(draft.tvaGlobalePct);
        if (draft.notes != null) notifier.setNotes(draft.notes);
        if (draft.referenceExterne != null) {
          notifier.setReferenceExterne(draft.referenceExterne);
        }
        if (draft.conditionsReglement != null) {
          notifier.setConditionsReglement(draft.conditionsReglement);
        }
        for (final l in draft.lignes) {
          notifier.ajouterLigne(l);
        }
      });
    }

    // Écoute les changements du formulaire pour la sauvegarde automatique
    _subscription = ref.listenManual(
      documentFormProvider(_key),
      (prev, next) {
        _dernierEtat = next;
        if (next.pieceId != null && prev?.pieceId == null) {
          _draftService.supprimerDocument(_draftType);
        }
        if (next.documentCreeeId != null) {
          _estSoumis = true;
          _timerSauvegarde?.cancel();
          _draftService.supprimerDocument(_draftType);
          return;
        }
        if (!_estSoumis &&
            _brouillonActif &&
            widget.documentId == null &&
            next.lignes.isNotEmpty) {
          _planifierSauvegarde(next);
        }
      },
    );
  }

  /// Brouillons locaux pour les pièces autres que la facture : la facture,
  /// elle, est enregistrée en base au fil de la saisie (comme Sage).
  bool get _brouillonActif => widget.type != DocumentType.facture;

  void _planifierSauvegarde(DocumentFormState state) {
    _timerSauvegarde?.cancel();
    _timerSauvegarde = Timer(const Duration(milliseconds: 1500), () {
      _sauvegarderBrouillon(state);
    });
  }

  Future<void> _sauvegarderBrouillon(DocumentFormState state) async {
    if (_estSoumis || widget.documentId != null || state.lignes.isEmpty) return;
    await _draftService.sauvegarderDocument(
      draftType: _draftType,
      clientId: state.clientId,
      clientNom: state.clientNom,
      storeId: state.storeId,
      dateDocument: state.dateDocument,
      remiseGlobalePct: state.remiseGlobalePct,
      appliquerTva: state.appliquerTva,
      tvaGlobalePct: state.tvaGlobalePct,
      notes: state.notes,
      referenceExterne: state.referenceExterne,
      conditionsReglement: state.conditionsReglement,
      lignes: state.lignes.map((l) => l.input).toList(),
    );
  }

  @override
  void dispose() {
    _subscription?.close();
    _timerSauvegarde?.cancel();
    final state = _dernierEtat;
    if (!_estSoumis &&
        _brouillonActif &&
        widget.documentId == null &&
        state != null &&
        state.lignes.isNotEmpty) {
      _draftService.sauvegarderDocument(
        draftType: _draftType,
        clientId: state.clientId,
        clientNom: state.clientNom,
        storeId: state.storeId,
        dateDocument: state.dateDocument,
        remiseGlobalePct: state.remiseGlobalePct,
        appliquerTva: state.appliquerTva,
        tvaGlobalePct: state.tvaGlobalePct,
        notes: state.notes,
        referenceExterne: state.referenceExterne,
        conditionsReglement: state.conditionsReglement,
        lignes: state.lignes.map((l) => l.input).toList(),
      );
    }
    super.dispose();
  }

  void _invaliderTout(int docId) {
    ref.invalidate(proformasProvider);
    ref.invalidate(bonsCommandeProvider);
    ref.invalidate(preparationsLivraisonProvider);
    ref.invalidate(bonsLivraisonProvider);
    ref.invalidate(bonsRetourProvider);
    ref.invalidate(avoirsProvider);
    ref.invalidate(facturesV2Provider);
    ref.invalidate(documentParIdProvider(docId));
  }

  /// Vrai pendant « Imprimer… » : la navigation vers la fiche créée attend
  /// la fin de l'impression (géré par [_imprimerSous]).
  bool _impressionEnCours = false;

  /// « Imprimer… » (comme Sage) : demande le type (Proforma, BC, BL,
  /// Facture), enregistre la vente dans ce type, l'imprime, puis ouvre la
  /// fiche du document créé.
  Future<void> _imprimerSous() async {
    final choix = await showChoixTypeImpressionDialog(context);
    if (choix == null || !mounted) return;
    final cible = choix.type;
    final sage = ref.read(documentFormProvider(_key)).estSaisieSage;

    final notifier = ref.read(documentFormProvider(_key).notifier);
    _impressionEnCours = true;
    int? id;
    try {
      id = await notifier.enregistrerSous(cible);
      if (id == null || !mounted) return;
      if (cible.estSortieStock || cible == DocumentType.facture) {
        invalidateStockDependentProviders(ref);
      }
      try {
        final doc =
            await ref.read(commercialDocumentRepositoryProvider).getParId(id);
        final settings = await ref.read(appSettingsProvider.future);
        if (doc != null) {
          await imprimerAuFormat(
            choix.format,
            document: doc.toPrintableDocument(),
            settings: settings,
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('${cible.libelle} enregistré, mais l\'impression '
                'a échoué : $e'),
            backgroundColor: AppColors.warning,
          ));
        }
      }
    } finally {
      _impressionEnCours = false;
    }
    if (!mounted) return;
    if (sage && cible == DocumentType.facture) {
      // Comme Sage : la facture imprimée reste ouverte.
      _invaliderTout(id);
      return;
    }
    context.pushReplacement('${routePrefixPourType(cible)}/$id');
  }

  // ── Saisie Sage (facture) ─────────────────────────────────────────────────

  DocumentFormNotifier get _notifier =>
      ref.read(documentFormProvider(_key).notifier);

  void _message(String texte, {Color? couleur}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(texte), backgroundColor: couleur));
  }

  /// Bouton « Règlement » : encaisse tout ou partie de la facture.
  Future<void> _regler() async {
    final etat = ref.read(documentFormProvider(_key));
    if (etat.resteAPayer <= 0.01) {
      _message('Cette facture est déjà réglée.');
      return;
    }
    final saisie = await showReglementDialog(context, reste: etat.resteAPayer);
    if (saisie == null || !mounted) return;
    final aRendre = await _notifier.regler(saisie.montant, saisie.mode);
    if (aRendre == null || !mounted) return;
    final id = ref.read(documentFormProvider(_key)).factureId;
    if (id != null) _invaliderTout(id);
    _message(
      aRendre > 0.01
          ? 'Règlement enregistré — rendre '
              '${CurrencyFormatter.format(aRendre)} au client'
          : 'Règlement enregistré',
      couleur: aRendre > 0.01 ? AppColors.warning : AppColors.success,
    );
  }

  /// Fermeture (bouton, Échap ou flèche retour) : la facture est enregistrée,
  /// comme dans Sage. Retourne true si l'écran peut se fermer.
  Future<bool> _preparerFermeture() async {
    final etat = ref.read(documentFormProvider(_key));
    if (!etat.estSaisieSage) return true;
    final id = etat.factureId;

    if (etat.lignes.isEmpty) {
      if (id == null) return true;
      // Facture vidée de ses articles : on l'annule (stock remis).
      final dejaPaye = etat.montantDejaPaye ?? 0;
      final confirme = dejaPaye <= 0.01 && etat.pieceId != null ||
          await _confirmer(
            'Facture vide',
            'La facture ${etat.numeroPiece ?? ''} n\'a plus d\'article. '
                'Elle va être annulée'
                '${dejaPaye > 0.01 ? ' et ${CurrencyFormatter.format(dejaPaye)} rendus au client' : ''}.',
            'Annuler la facture',
          );
      if (!confirme) return false;
      final ok = await _notifier.annulerFactureVide();
      if (ok) {
        _invaliderTout(id);
        invalidateStockDependentProviders(ref);
      }
      return ok;
    }

    if (!await _notifier.enregistrerMaintenant()) {
      if (!mounted) return false;
      return _confirmer(
        'Facture non enregistrée',
        'La dernière modification n\'a pas pu être enregistrée. '
            'Fermer quand même (elle sera perdue) ?',
        'Fermer',
      );
    }
    final enregistre = ref.read(documentFormProvider(_key));
    final idFinal = enregistre.factureId;
    if (idFinal != null) {
      _invaliderTout(idFinal);
      invalidateStockDependentProviders(ref);
    }
    return true;
  }

  Future<bool> _confirmer(String titre, String texte, String action) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(titre),
        content: Text(texte),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Retour')),
          AppButton(
              label: action, onPressed: () => Navigator.of(ctx).pop(true)),
        ],
      ),
    );
    return ok == true;
  }

  bool _fermetureEnCours = false;

  /// Passe à true une fois la facture enregistrée : le [PopScope] laisse
  /// alors l'écran se fermer.
  bool _fermetureAutorisee = false;

  Future<void> _fermer() async {
    if (_fermetureEnCours) return;
    _fermetureEnCours = true;
    try {
      if (await _preparerFermeture() && mounted) {
        setState(() => _fermetureAutorisee = true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (context.canPop()) {
            context.pop();
          } else {
            context.go(widget.routePrefix);
          }
        });
      }
    } finally {
      _fermetureEnCours = false;
    }
  }

  /// Bouton « Nouvelle » : la facture en cours est enregistrée, on en
  /// commence une autre.
  Future<void> _nouvelle() async {
    if (!await _preparerFermeture() || !mounted) return;
    if (widget.documentId != null) {
      context.pushReplacement('${widget.routePrefix}/new');
    } else {
      _notifier.nouvelleSaisie();
    }
  }

  Future<List<ArticleEntity>> _chercherArticles(String query) =>
      ref.read(articleRepositoryProvider).searchArticles(query);

  /// Coût de revient (CMUP) par article, pour l'alerte « vente à perte ».
  final Map<int, double> _coutParArticle = {};
  final Set<int> _coutsEnChargement = {};

  /// Pas d'alerte « vente à perte » sur un avoir ou un bon de retour
  /// (marchandise qui revient), ni pour qui ne voit pas les prix d'achat.
  bool get _alerteVenteAPerteActive =>
      widget.type != DocumentType.avoir &&
      widget.type != DocumentType.bonRetour &&
      Permissions.peutVoirPrixAchat(ref.read(sessionProvider));

  /// Charge (une fois par article) le coût de revient des lignes saisies.
  void _chargerCoutsManquants(List<DocumentLigneFormItem> lignes) {
    if (!_alerteVenteAPerteActive) return;
    for (final ligne in lignes) {
      final id = ligne.input.articleId;
      if (_coutParArticle.containsKey(id) || !_coutsEnChargement.add(id)) {
        continue;
      }
      ref.read(articleRepositoryProvider).getArticleById(id).then((article) {
        if (article != null && mounted) {
          setState(() => _coutParArticle[id] = article.prixAchat);
        }
      }).whenComplete(() => _coutsEnChargement.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final formState = ref.watch(documentFormProvider(_key));
    final notifier = ref.read(documentFormProvider(_key).notifier);
    _chargerCoutsManquants(formState.lignes);

    // Navigation automatique après enregistrement réussi
    ref.listen(documentFormProvider(_key), (prev, next) {
      if (next.documentCreeeId != null &&
          prev?.documentCreeeId != next.documentCreeeId) {
        _invaliderTout(next.documentCreeeId!);
        if (next.estModificationVente) {
          invalidateStockDependentProviders(ref);
          final aRendre = next.montantARendre;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 8),
              content: Text(aRendre > 0
                  ? 'Vente modifiée — rendre '
                      '${CurrencyFormatter.format(aRendre)} au client'
                  : 'Vente modifiée'),
              backgroundColor:
                  aRendre > 0 ? AppColors.warning : AppColors.success,
            ),
          );
        }
        if (_impressionEnCours) {
          // Navigation faite par _imprimerSous, après l'impression.
        } else if (widget.documentId == null) {
          context
              .pushReplacement('${widget.routePrefix}/${next.documentCreeeId}');
        } else {
          if (context.canPop()) context.pop();
        }
      }
      if (next.error != null && prev?.error != next.error) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(next.error!), backgroundColor: AppColors.danger),
        );
      }
      if (next.info != null && prev?.infoSeq != next.infoSeq) {
        _message(next.info!, couleur: AppColors.warning);
      }
    });

    // Brut HT = somme des totaux lignes avant remise globale
    final sousTotalHt =
        formState.lignes.fold(0.0, (s, l) => s + l.totaux.totalHt);
    final sage = formState.estSaisieSage;
    // Magasin et date fixés une fois la facture enregistrée (le stock est
    // déjà sorti de ce magasin).
    final enTeteFige = sage && formState.factureId != null;

    final ecran = Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(_titre(formState)),
        actions: [
          if (sage) _IndicateurEnregistrement(formState: formState),
          if (sage && formState.factureId != null)
            TextButton.icon(
              icon: const Icon(Icons.description_outlined, size: 18),
              label: const Text('Fiche'),
              onPressed: () async {
                final id = formState.factureId!;
                if (!await _preparerFermeture() || !context.mounted) return;
                setState(() => _fermetureAutorisee = true);
                context.pushReplacement('${widget.routePrefix}/$id');
              },
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DocumentHeaderForm(
              clientId: formState.clientId,
              clientNom: formState.clientNom,
              storeId: formState.storeId,
              dateDocument: formState.dateDocument,
              referenceExterne: formState.referenceExterne,
              conditionsReglement: formState.conditionsReglement,
              // Masqués à la création d'une vente comptoir (facture neuve) :
              // inutiles pour une vente rapide, mais toujours visibles en
              // édition ou pour une facture comptabilisée.
              showReference: (widget.type == DocumentType.facture ||
                      widget.type == DocumentType.factureComptabilisee) &&
                  !formState.estVenteComptoirDirecte,
              showConditions: (widget.type == DocumentType.facture ||
                      widget.type == DocumentType.factureComptabilisee) &&
                  !formState.estVenteComptoirDirecte,
              onClientChanged: notifier.setClient,
              onStoreChanged: enTeteFige ? null : notifier.setStore,
              onDateChanged: enTeteFige ? null : notifier.setDate,
              onReferenceChanged: notifier.setReferenceExterne,
              onConditionsChanged: notifier.setConditionsReglement,
            ),
            const SizedBox(height: 8),
            DocumentLinesEditor(
              lignes: formState.lignes,
              onSearchArticle: _chercherArticles,
              onAjouter: (input) => notifier.ajouterLigne(input, atStart: true),
              onAjouterScan: (input) =>
                  notifier.ajouterLigne(input, atStart: true, fusionner: true),
              onCreateArticle: (context, texteSaisi) =>
                  ArticleQuickCreateDialog.show(context,
                      nomInitial: texteSaisi),
              onMettreAJour: notifier.mettreAJourLigne,
              onSupprimer: notifier.supprimerLigne,
              coutParArticle: _coutParArticle,
              conditionnementsParArticle: {
                for (final id in {
                  for (final l in formState.lignes) l.input.articleId,
                })
                  if (ref.watch(conditionnementsArticleProvider(id)).valueOrNull
                      case final c?)
                    id: c,
              },
              articlesRecents: formState.storeId == null
                  ? const []
                  : ref
                          .watch(articlesRecentsProvider(formState.storeId!))
                          .valueOrNull ??
                      const [],
            ),
            const SizedBox(height: 8),
            DocumentTotalsFooter(
              totalHtBrut: sousTotalHt,
              totalHt: formState.totalHt,
              totalTva: formState.totalTva,
              totalTtc: formState.totalTtc,
              remiseGlobalePct: formState.remiseGlobalePct,
              appliquerTva: formState.appliquerTva,
              tvaGlobalePct: formState.tvaGlobalePct,
              onRemiseChanged: notifier.setRemiseGlobale,
              onAppliquerTvaChanged: notifier.setAppliquerTva,
              onTvaChanged: notifier.setTvaGlobale,
            ),
            if (!sage && formState.estModificationVente) ...[
              const SizedBox(height: 24),
              _RecapPaiementModification(
                dejaPaye: formState.montantDejaPaye!,
                nouveauTotal: formState.totalTtc,
              ),
            ],
            if (!sage && formState.estVenteComptoirDirecte) ...[
              const SizedBox(height: 24),
              SalePaymentSection(
                totalTtc: formState.totalTtc,
                clientSelectionne: formState.clientId != null,
                montantPaye: formState.montantPayeInitial,
                modePaiement: formState.modePaiementInitial,
                onMontantChanged: notifier.setMontantPaye,
                onModeChanged: notifier.setModePaiement,
              ),
            ],
          ],
        ),
      ),
      bottomNavigationBar: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        child: sage ? _barreSage(formState) : _barreClassique(formState),
      ),
    );

    if (!sage) return ecran;
    // Fermer = enregistrer, comme dans Sage (flèche retour comprise).
    return PopScope(
      canPop: _fermetureAutorisee,
      onPopInvokedWithResult: (aFerme, _) {
        if (!aFerme) _fermer();
      },
      child: ecran,
    );
  }

  String _titre(DocumentFormState s) {
    if (s.estSaisieSage) {
      if (s.numeroPiece != null) return 'Facture ${s.numeroPiece}';
      return widget.documentId == null ? 'Nouvelle facture' : 'Facture';
    }
    return widget.documentId == null
        ? 'Nouveau ${widget.type.libelle}'
        : 'Modifier ${widget.type.libelle}';
  }

  Widget _barreClassique(DocumentFormState formState) {
    final notifier = _notifier;
    return Row(
      children: [
        // Total toujours visible, sans descendre en bas de page.
        Expanded(
          child: Text(
            'Total : ${CurrencyFormatter.format(formState.totalTtc)}',
            style: AppTextStyles.h3,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        TextButton(
          onPressed: () {
            if (context.canPop()) context.pop();
          },
          child: const Text('Annuler'),
        ),
        const SizedBox(width: 12),
        if (formState.estVenteComptoirDirecte) ...[
          OutlinedButton.icon(
            icon: const Icon(Icons.print_outlined),
            label: const Text('Imprimer…'),
            onPressed: formState.peutEnregistrer && !formState.isLoading
                ? _imprimerSous
                : null,
          ),
          const SizedBox(width: 12),
        ],
        AppButton(
          label: formState.estVenteComptoirDirecte
              ? 'Enregistrer la vente'
              : 'Enregistrer',
          icon: Icons.save_outlined,
          isLoading: formState.isLoading,
          onPressed: formState.peutEnregistrer && !formState.isLoading
              ? notifier.sauvegarder
              : null,
        ),
      ],
    );
  }

  /// Barre du bas de la saisie Sage : total, réglé, reste, puis Fermer,
  /// Nouvelle, Imprimer et Règlement.
  Widget _barreSage(DocumentFormState formState) {
    final dejaPaye = formState.montantDejaPaye ?? 0;
    final reste = formState.resteAPayer;
    final peutAgir = formState.peutEnregistrer;
    return Row(
      children: [
        Expanded(
          child: Wrap(
            spacing: 18,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Total : ${CurrencyFormatter.format(formState.totalTtc)}',
                  style: AppTextStyles.h3),
              if (formState.factureId != null) ...[
                Text('Réglé : ${CurrencyFormatter.format(dejaPaye)}',
                    style: AppTextStyles.body),
                Text(
                  reste > 0.01
                      ? 'Reste : ${CurrencyFormatter.format(reste)}'
                      : 'Soldée',
                  style: AppTextStyles.bodyBold.copyWith(
                      color:
                          reste > 0.01 ? AppColors.danger : AppColors.success),
                ),
              ],
            ],
          ),
        ),
        TextButton(onPressed: _fermer, child: const Text('Fermer')),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.add_rounded, size: 18),
          label: const Text('Nouvelle'),
          onPressed: formState.lignes.isEmpty && formState.factureId == null
              ? null
              : _nouvelle,
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.print_outlined, size: 18),
          label: const Text('Imprimer…'),
          onPressed: peutAgir ? _imprimerSous : null,
        ),
        const SizedBox(width: 8),
        AppButton(
          label: 'Règlement',
          icon: Icons.payments_outlined,
          onPressed: peutAgir && reste > 0.01 ? _regler : null,
        ),
      ],
    );
  }
}

/// Où en est l'enregistrement automatique de la facture (barre de titre).
class _IndicateurEnregistrement extends StatelessWidget {
  final DocumentFormState formState;
  const _IndicateurEnregistrement({required this.formState});

  @override
  Widget build(BuildContext context) {
    final (icone, texte, couleur) = switch (formState.etatEnregistrement) {
      EtatEnregistrement.enCours => (
          Icons.sync_rounded,
          'Enregistrement…',
          AppColors.textSecondary
        ),
      EtatEnregistrement.enregistre => (
          Icons.cloud_done_outlined,
          'Enregistrée',
          AppColors.success
        ),
      EtatEnregistrement.echec => (
          Icons.error_outline_rounded,
          'Non enregistrée',
          AppColors.danger
        ),
      EtatEnregistrement.aucun => (
          Icons.edit_note_rounded,
          'Enregistrée dès le 1er article',
          AppColors.textSecondary
        ),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icone, size: 16, color: couleur),
          const SizedBox(width: 4),
          Text(texte, style: TextStyle(fontSize: 12.5, color: couleur)),
        ],
      ),
    );
  }
}

/// Encadré affiché pendant la modification d'une vente validée : rappelle
/// ce que le client a déjà payé et indique, en direct, s'il faut lui rendre
/// de l'argent ou s'il reste à payer.
class _RecapPaiementModification extends StatelessWidget {
  final double dejaPaye;
  final double nouveauTotal;

  const _RecapPaiementModification({
    required this.dejaPaye,
    required this.nouveauTotal,
  });

  @override
  Widget build(BuildContext context) {
    final difference = dejaPaye - nouveauTotal;
    final aRendre = difference > 0.01;
    final resteAPayer = difference < -0.01;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Paiement', style: AppTextStyles.h3),
          const SizedBox(height: 12),
          _ligne('Déjà payé par le client', dejaPaye),
          const SizedBox(height: 6),
          _ligne('Nouveau total', nouveauTotal),
          if (aRendre || resteAPayer) ...[
            const Divider(height: 20, color: AppColors.border),
            _ligne(
              aRendre ? 'À rendre au client' : 'Reste à payer',
              difference.abs(),
              couleur: aRendre ? AppColors.warning : AppColors.danger,
            ),
          ],
          if (resteAPayer) ...[
            const SizedBox(height: 6),
            Text(
              'Le reste pourra être encaissé depuis la facture '
              '(bouton Paiement).',
              style: AppTextStyles.caption,
            ),
          ],
        ],
      ),
    );
  }

  Widget _ligne(String libelle, double montant, {Color? couleur}) => Row(
        children: [
          Expanded(
            child: Text(
              libelle,
              style: couleur == null
                  ? AppTextStyles.body
                  : AppTextStyles.bodyBold.copyWith(color: couleur),
            ),
          ),
          Text(
            CurrencyFormatter.format(montant),
            style: AppTextStyles.bodyBold
                .copyWith(color: couleur ?? AppColors.textPrimary),
          ),
        ],
      );
}

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/providers/session_provider.dart';
import '../../../domain/entities/document_type.dart';
import '../../../domain/entities/document_input.dart';
import '../../../domain/entities/user.dart';
import '../../../domain/exceptions/stock_insuffisant_exception.dart';
import '../../../domain/repositories/commercial_document_repository.dart';
import '../../../core/services/tva_calculation_service.dart';
import 'commercial_document_providers.dart';

// ── État du formulaire ───────────────────────────────────────────────────────

/// Ligne dans le formulaire avec son input et ses totaux calculés.
class DocumentLigneFormItem {
  final DocumentLigneInput input;
  final DocumentLineTotals totaux;

  const DocumentLigneFormItem({
    required this.input,
    required this.totaux,
  });

  DocumentLigneFormItem copyWith({
    DocumentLigneInput? input,
    DocumentLineTotals? totaux,
  }) =>
      DocumentLigneFormItem(
        input: input ?? this.input,
        totaux: totaux ?? this.totaux,
      );
}

class DocumentFormState {
  final DocumentType type;
  final int? editDocumentId; // null = nouveau document
  final int? clientId;
  final String? clientNom;
  final int? storeId;
  final DateTime dateDocument;
  final double remiseGlobalePct;

  /// TVA appliquée au niveau du document (pas par ligne).
  final bool appliquerTva;

  /// Taux de TVA global en % (ex : 18.0, 10.0, 5.0). Conservé même
  /// quand [appliquerTva] est false afin de le restaurer si l'utilisateur
  /// re-coche la case.
  final double tvaGlobalePct;

  final List<DocumentLigneFormItem> lignes;
  final String? notes;
  final String? referenceExterne;
  final String? conditionsReglement;
  final bool isLoading;
  final String? error;
  final int? documentCreeeId; // renseigné après enregistrement réussi

  /// Type réellement enregistré (peut différer de [type] quand la vente
  /// est imprimée comme Proforma / BC / BL). Sert à la navigation.
  final DocumentType? typeCree;

  /// Montant payé tel que saisi par le commerçant à la création d'une
  /// vente comptoir. `null` tant qu'il n'y a pas touché : dans ce cas
  /// [montantPayeInitial] suit automatiquement le total TTC (le cas le
  /// plus fréquent — le client paie tout). Ignoré en mode édition et
  /// pour les autres types de document.
  final double? montantPayeSaisi;
  final String modePaiementInitial;

  /// Montant déjà encaissé sur la vente en cours de modification. Non null
  /// uniquement quand on modifie une vente validée non comptabilisée
  /// (voir [estModificationVente]).
  final double? montantDejaPaye;

  /// Montant à rendre au client, renseigné après l'enregistrement d'une
  /// modification de vente qui a fait baisser le total sous le montant payé.
  final double montantARendre;

  /// Facture créée par l'enregistrement automatique d'une nouvelle vente
  /// (voir [estSaisieSage]). Null tant qu'aucun article n'a été saisi.
  final int? pieceId;

  /// Numéro de la facture en cours de saisie (FAC-…), une fois enregistrée.
  final String? numeroPiece;

  final EtatEnregistrement etatEnregistrement;

  /// Message ponctuel à afficher (monnaie à rendre…), avec un compteur
  /// pour afficher deux fois de suite le même message.
  final String? info;
  final int infoSeq;

  const DocumentFormState({
    required this.type,
    this.editDocumentId,
    this.clientId,
    this.clientNom,
    this.storeId,
    required this.dateDocument,
    this.remiseGlobalePct = 0,
    this.appliquerTva = false,
    this.tvaGlobalePct = 18.0,
    this.lignes = const [],
    this.notes,
    this.referenceExterne,
    this.conditionsReglement,
    this.isLoading = false,
    this.error,
    this.documentCreeeId,
    this.typeCree,
    this.montantPayeSaisi,
    this.modePaiementInitial = 'especes',
    this.montantDejaPaye,
    this.montantARendre = 0,
    this.pieceId,
    this.numeroPiece,
    this.etatEnregistrement = EtatEnregistrement.aucun,
    this.info,
    this.infoSeq = 0,
  });

  /// Saisie de facture façon Sage : la facture est enregistrée dès le
  /// premier article puis à chaque modification ; fermer l'écran ne perd
  /// rien, et on la rouvre depuis la liste pour la compléter. Le paiement
  /// se fait à part (bouton « Règlement »).
  ///
  /// Concerne une nouvelle vente, ou la réouverture d'une vente validée non
  /// comptabilisée (voir [estModificationVente]).
  bool get estSaisieSage =>
      type == DocumentType.facture &&
      (editDocumentId == null || montantDejaPaye != null);

  /// Facture enregistrée correspondant à la saisie (null : pas encore).
  int? get factureId => editDocumentId ?? pieceId;

  /// Reste à payer sur la facture enregistrée.
  double get resteAPayer {
    final r = totalTtc - (montantDejaPaye ?? 0);
    return r < 0 ? 0 : r;
  }

  /// Vrai quand on modifie une vente déjà validée (et payée en tout ou
  /// partie) mais pas encore comptabilisée.
  bool get estModificationVente =>
      editDocumentId != null && montantDejaPaye != null;

  /// Vrai pour une vente comptoir créée directement (pas via la chaîne
  /// documentaire Proforma/BC/PL/BL/Avoir, pas en édition) : c'est le seul
  /// cas où le paiement est saisi dans ce formulaire.
  bool get estVenteComptoirDirecte =>
      type == DocumentType.facture && editDocumentId == null;

  double get montantPayeInitial => montantPayeSaisi ?? totalTtc;

  // ── Totaux calculés ──────────────────────────────────────────────────────

  double get _sousTotalHt => lignes.fold(0.0, (s, l) => s + l.totaux.totalHt);

  double get facteurRemise => 1 - remiseGlobalePct / 100;

  /// Total HT après remise globale. Les lignes sont calculées sans TVA
  /// (tauxTva=0) : la TVA est appliquée au niveau du document.
  double get totalHt => _arrondir(_sousTotalHt * facteurRemise);

  /// Montant TVA global = Total HT × taux / 100 si [appliquerTva], sinon 0.
  double get totalTva =>
      appliquerTva ? _arrondir(totalHt * tvaGlobalePct / 100) : 0.0;

  double get totalTtc => _arrondir(totalHt + totalTva);

  double _arrondir(double v) => (v * 100).round() / 100;

  bool get peutEnregistrer => lignes.isNotEmpty && storeId != null;

  DocumentFormState copyWith({
    int? clientId,
    String? clientNom,
    bool clearClient = false,
    int? storeId,
    DateTime? dateDocument,
    double? remiseGlobalePct,
    bool? appliquerTva,
    double? tvaGlobalePct,
    List<DocumentLigneFormItem>? lignes,
    String? notes,
    String? referenceExterne,
    String? conditionsReglement,
    bool? isLoading,
    String? error,
    bool clearError = false,
    int? documentCreeeId,
    DocumentType? typeCree,
    double? montantPayeSaisi,
    String? modePaiementInitial,
    double? montantDejaPaye,
    double? montantARendre,
    int? pieceId,
    String? numeroPiece,
    EtatEnregistrement? etatEnregistrement,
    String? info,
  }) =>
      DocumentFormState(
        type: type,
        editDocumentId: editDocumentId,
        clientId: clearClient ? null : (clientId ?? this.clientId),
        clientNom: clearClient ? null : (clientNom ?? this.clientNom),
        storeId: storeId ?? this.storeId,
        dateDocument: dateDocument ?? this.dateDocument,
        remiseGlobalePct: remiseGlobalePct ?? this.remiseGlobalePct,
        appliquerTva: appliquerTva ?? this.appliquerTva,
        tvaGlobalePct: tvaGlobalePct ?? this.tvaGlobalePct,
        lignes: lignes ?? this.lignes,
        notes: notes ?? this.notes,
        referenceExterne: referenceExterne ?? this.referenceExterne,
        conditionsReglement: conditionsReglement ?? this.conditionsReglement,
        isLoading: isLoading ?? this.isLoading,
        error: clearError ? null : (error ?? this.error),
        documentCreeeId: documentCreeeId ?? this.documentCreeeId,
        typeCree: typeCree ?? this.typeCree,
        montantPayeSaisi: montantPayeSaisi ?? this.montantPayeSaisi,
        modePaiementInitial: modePaiementInitial ?? this.modePaiementInitial,
        montantDejaPaye: montantDejaPaye ?? this.montantDejaPaye,
        montantARendre: montantARendre ?? this.montantARendre,
        pieceId: pieceId ?? this.pieceId,
        numeroPiece: numeroPiece ?? this.numeroPiece,
        etatEnregistrement: etatEnregistrement ?? this.etatEnregistrement,
        info: info ?? this.info,
        infoSeq: info != null ? infoSeq + 1 : infoSeq,
      );

  /// Contenu enregistré de la pièce : deux états de même signature n'ont
  /// rien de différent à enregistrer.
  String get signature => [
        storeId,
        clientId,
        dateDocument.toIso8601String(),
        remiseGlobalePct,
        appliquerTva,
        tvaGlobalePct,
        notes,
        referenceExterne,
        conditionsReglement,
        for (final l in lignes)
          '${l.input.articleId}|${l.input.articleNom}|${l.input.quantite}|'
              '${l.input.prixUnitaireHt}|${l.input.remiseLignePct}|'
              '${l.input.conditionnement}|${l.input.facteurConditionnement}',
      ].join('§');
}

/// Où en est l'enregistrement automatique d'une saisie Sage.
enum EtatEnregistrement { aucun, enCours, enregistre, echec }

// ── Notifier ─────────────────────────────────────────────────────────────────

class DocumentFormNotifier extends StateNotifier<DocumentFormState> {
  final Ref _ref;
  final _tva = const TVACalculationService();

  DocumentFormNotifier(this._ref, DocumentType type, {int? editDocumentId})
      : _autoActif = editDocumentId == null,
        super(DocumentFormState(
          type: type,
          editDocumentId: editDocumentId,
          dateDocument: DateTime.now(),
        ));

  /// Lus avant le premier enregistrement (voir [_planifierEnregistrement])
  /// et gardés : l'enregistrement de la fermeture se termine après la
  /// destruction du provider, quand `_ref` n'est plus utilisable.
  late final CommercialDocumentRepository _repo =
      _ref.read(commercialDocumentRepositoryProvider);
  late final UserEntity? _session = _ref.read(sessionProvider);

  void _preparerAcces() {
    _repo;
    _session;
  }

  // ── Enregistrement automatique (saisie Sage) ──────────────────────────────

  /// Faux pendant le chargement d'une facture existante : les lignes
  /// rechargées ne sont pas une modification à enregistrer.
  bool _autoActif;
  Timer? _minuterie;
  Future<bool> _file = Future.value(true);
  String? _signatureEnregistree;
  List<DocumentLigneFormItem> _lignesEnregistrees = const [];

  /// Délai entre la dernière frappe et l'enregistrement.
  static const delaiEnregistrement = Duration(milliseconds: 800);

  @override
  set state(DocumentFormState value) {
    super.state = value;
    _planifierEnregistrement();
  }

  void _planifierEnregistrement() {
    if (!_autoActif || !state.estSaisieSage) return;
    if (state.lignes.isEmpty || state.storeId == null) return;
    if (state.signature == _signatureEnregistree) return;
    _preparerAcces();
    _minuterie?.cancel();
    _minuterie = Timer(delaiEnregistrement, enregistrerMaintenant);
  }

  /// Fin du chargement d'une facture existante : son contenu est celui de
  /// la base, et les modifications suivantes seront enregistrées.
  void terminerChargement() {
    _signatureEnregistree = state.signature;
    _lignesEnregistrees = state.lignes;
    _autoActif = true;
    if (state.estSaisieSage) {
      super.state =
          state.copyWith(etatEnregistrement: EtatEnregistrement.enregistre);
    }
  }

  /// Enregistre tout de suite ce qui ne l'est pas encore (et attend un
  /// enregistrement en cours). Retourne false en cas d'échec.
  Future<bool> enregistrerMaintenant() {
    _minuterie?.cancel();
    if (mounted) _preparerAcces();
    final suivant = _file.then((_) => _enregistrerAuto());
    _file = suivant.catchError((_) => false);
    return suivant;
  }

  /// Vrai si la saisie contient des modifications pas encore enregistrées.
  bool get aDesModifications =>
      state.estSaisieSage &&
      state.lignes.isNotEmpty &&
      state.signature != _signatureEnregistree;

  void _majSiActif(DocumentFormState Function(DocumentFormState) maj) {
    if (mounted) state = maj(state);
  }

  /// [fige] : état à enregistrer quand le notifier est détruit (son
  /// `state` n'est alors plus lisible).
  Future<bool> _enregistrerAuto([DocumentFormState? fige]) async {
    final instantane = fige ?? state;
    if (!_autoActif || !instantane.estSaisieSage) return true;
    if (instantane.lignes.isEmpty || instantane.storeId == null) return true;
    final signature = instantane.signature;
    if (signature == _signatureEnregistree) return true;

    _majSiActif((s) => s.copyWith(
        etatEnregistrement: EtatEnregistrement.enCours, clearError: true));
    final session = _session;
    final input = _construireInput(instantane, DocumentType.facture);
    try {
      final id = instantane.factureId;
      if (id == null) {
        final nouveau = await _repo.creerVenteRapide(
          input,
          montantPayeInitial: 0,
          userId: session?.id ?? 0,
          userNom: session?.nom ?? '',
        );
        final doc = await _repo.getParId(nouveau);
        _signatureEnregistree = signature;
        _lignesEnregistrees = instantane.lignes;
        _majSiActif((s) => s.copyWith(
              pieceId: nouveau,
              numeroPiece: doc?.numero,
              montantDejaPaye: 0,
              etatEnregistrement: EtatEnregistrement.enregistre,
            ));
      } else {
        final aRendre = await _repo.modifierVente(
          id,
          input,
          userId: session?.id ?? 0,
          userNom: session?.nom ?? '',
        );
        _signatureEnregistree = signature;
        _lignesEnregistrees = instantane.lignes;
        final dejaPaye = instantane.montantDejaPaye ?? 0;
        _majSiActif((s) => s.copyWith(
              montantDejaPaye: dejaPaye > instantane.totalTtc
                  ? instantane.totalTtc
                  : dejaPaye,
              montantARendre: aRendre,
              etatEnregistrement: EtatEnregistrement.enregistre,
              info: aRendre > 0.01
                  ? 'Total en baisse : rendre '
                      '${aRendre.toStringAsFixed(0)} FCFA au client'
                  : null,
            ));
      }
      return true;
    } on StockInsuffisantException catch (e) {
      // Comme Sage : la ligne qui dépasse le stock est refusée, la facture
      // revient à son dernier état enregistré.
      _majSiActif((s) => s.copyWith(
            lignes: _lignesEnregistrees,
            error: e.toString(),
            etatEnregistrement: s.factureId == null
                ? EtatEnregistrement.aucun
                : EtatEnregistrement.enregistre,
          ));
      return false;
    } catch (e) {
      _majSiActif((s) => s.copyWith(
            error: 'Facture non enregistrée : $e',
            etatEnregistrement: EtatEnregistrement.echec,
          ));
      return false;
    }
  }

  /// Bouton « Règlement » : enregistre la facture puis encaisse
  /// [montantRecu]. Retourne la monnaie à rendre, ou null en cas d'échec
  /// (voir [DocumentFormState.error]).
  Future<double?> regler(double montantRecu, String modePaiement) async {
    if (!await enregistrerMaintenant()) return null;
    final id = state.factureId;
    if (id == null) return null;
    try {
      final aRendre = await _repo.reglerVente(
        id,
        montantRecu: montantRecu,
        modePaiement: modePaiement,
        userId: _session?.id ?? 0,
        userNom: _session?.nom ?? '',
      );
      final doc = await _repo.getParId(id);
      _majSiActif((s) => s.copyWith(
            montantDejaPaye: doc?.montantPaye ??
                (s.montantDejaPaye ?? 0) + montantRecu - aRendre,
          ));
      return aRendre;
    } catch (e) {
      _majSiActif((s) => s.copyWith(error: e.toString()));
      return null;
    }
  }

  /// Facture vidée de tous ses articles puis fermée : elle est annulée
  /// (stock remis, règlement éventuel rendu).
  Future<bool> annulerFactureVide() async {
    final id = state.factureId;
    if (id == null) return true;
    try {
      await _repo.annuler(
        id,
        userId: _session?.id ?? 0,
        userNom: _session?.nom ?? '',
        motif: 'facture vidée de ses articles',
      );
      _autoActif = false;
      return true;
    } catch (e) {
      _majSiActif((s) => s.copyWith(error: e.toString()));
      return false;
    }
  }

  /// Bouton « Nouvelle » : repart d'une facture vierge, dans le même
  /// magasin (la précédente est déjà enregistrée).
  void nouvelleSaisie() {
    _minuterie?.cancel();
    _signatureEnregistree = null;
    _lignesEnregistrees = const [];
    _autoActif = true;
    super.state = DocumentFormState(
      type: state.type,
      storeId: state.storeId,
      dateDocument: DateTime.now(),
    );
  }

  @override
  void dispose() {
    // Écran fermé sans passer par « Fermer » (menu latéral…) : on
    // enregistre quand même la dernière modification.
    _minuterie?.cancel();
    if (aDesModifications) {
      final fige = state;
      _file = _file.then((_) => _enregistrerAuto(fige));
    }
    super.dispose();
  }

  DocumentInput _construireInput(DocumentFormState s, DocumentType cible) {
    // Injecter le taux TVA global dans chaque ligne avant l'enregistrement
    // afin que le repository calcule des totaux cohérents.
    final tauxPourLignes = s.appliquerTva ? s.tvaGlobalePct : 0.0;
    final session = _session;
    return DocumentInput(
      type: cible,
      storeId: s.storeId!,
      clientId: s.clientId,
      dateDocument: s.dateDocument,
      remiseGlobalePct: s.remiseGlobalePct,
      lignes: s.lignes
          .map((l) => l.input.copyWith(tauxTva: tauxPourLignes))
          .toList(),
      notes: s.notes,
      referenceExterne: s.referenceExterne,
      conditionsReglement: s.conditionsReglement,
      createdById: session?.id,
      createdByNom: session?.nom,
    );
  }

  void setClient(int? id, String? nom) {
    if (id == null) {
      state = state.copyWith(clearClient: true);
    } else {
      state = state.copyWith(clientId: id, clientNom: nom);
    }
  }

  void setStore(int storeId) => state = state.copyWith(storeId: storeId);

  void setDate(DateTime date) => state = state.copyWith(dateDocument: date);

  void setRemiseGlobale(double pct) =>
      state = state.copyWith(remiseGlobalePct: pct);

  void setAppliquerTva(bool value) =>
      state = state.copyWith(appliquerTva: value);

  /// Met à jour le taux de TVA global (validation effectuée à l'enregistrement).
  void setTvaGlobale(double pct) => state = state.copyWith(tvaGlobalePct: pct);

  void setNotes(String? notes) => state = state.copyWith(notes: notes);

  void setReferenceExterne(String? ref) =>
      state = state.copyWith(referenceExterne: ref);

  void setConditionsReglement(String? cond) =>
      state = state.copyWith(conditionsReglement: cond);

  void setMontantPaye(double montant) =>
      state = state.copyWith(montantPayeSaisi: montant);

  void setModePaiement(String mode) =>
      state = state.copyWith(modePaiementInitial: mode);

  /// Active le mode « modification d'une vente validée » avec le montant
  /// déjà encaissé.
  void setMontantDejaPaye(double montant) =>
      state = state.copyWith(montantDejaPaye: montant);

  void setNumeroPiece(String numero) =>
      state = state.copyWith(numeroPiece: numero);

  // ── Gestion des lignes ────────────────────────────────────────────────────

  /// [atStart] = true lors d'un ajout par l'utilisateur (nouvel article
  /// → apparaît en haut de la liste). false lors du chargement depuis la
  /// base de données (initState) pour conserver l'ordre original.
  ///
  /// [fusionner] = true (scan douchette) : si l'article est déjà sur une
  /// ligne, sa quantité est augmentée au lieu d'ajouter une ligne — même
  /// livre scanné deux fois = quantité 2.
  void ajouterLigne(DocumentLigneInput input,
      {bool atStart = false, bool fusionner = false}) {
    if (fusionner) {
      // Même article dans le même lot (2 scans du carton = 2 cartons).
      final index = state.lignes.indexWhere((l) =>
          l.input.articleId == input.articleId &&
          l.input.conditionnement == input.conditionnement &&
          l.input.facteurConditionnement == input.facteurConditionnement);

      if (index >= 0) {
        final existante = state.lignes[index].input;
        mettreAJourLigne(index,
            existante.copyWith(quantite: existante.quantite + input.quantite));
        return;
      }
    }
    // Les lignes sont toujours calculées sans TVA : tauxTva forcé à 0
    // car la TVA est désormais gérée au niveau du document.
    final ligneHt = input.copyWith(tauxTva: 0);
    final totaux = _tva.calculerLigne(
      quantite: ligneHt.quantite,
      prixUnitaireHt: ligneHt.prixUnitaireHt,
      tauxTva: 0,
      remiseLignePct: ligneHt.remiseLignePct,
    );
    final item = DocumentLigneFormItem(input: ligneHt, totaux: totaux);
    state = state.copyWith(
      lignes: atStart ? [item, ...state.lignes] : [...state.lignes, item],
      clearError: true,
    );
  }

  void mettreAJourLigne(int index, DocumentLigneInput input) {
    final ligneHt = input.copyWith(tauxTva: 0);
    final totaux = _tva.calculerLigne(
      quantite: ligneHt.quantite,
      prixUnitaireHt: ligneHt.prixUnitaireHt,
      tauxTva: 0,
      remiseLignePct: ligneHt.remiseLignePct,
    );
    final newLignes = [...state.lignes];
    newLignes[index] = DocumentLigneFormItem(input: ligneHt, totaux: totaux);
    state = state.copyWith(lignes: newLignes);
  }

  void supprimerLigne(int index) {
    final newLignes = [...state.lignes]..removeAt(index);
    state = state.copyWith(lignes: newLignes);
  }

  void deplacerLigne(int oldIndex, int newIndex) {
    final newLignes = [...state.lignes];
    final item = newLignes.removeAt(oldIndex);
    final insertAt = newIndex > oldIndex ? newIndex - 1 : newIndex;
    newLignes.insert(insertAt, item);
    state = state.copyWith(lignes: newLignes);
  }

  // ── Enregistrement ────────────────────────────────────────────────────────

  /// Bouton « Imprimer… » de l'écran de vente : enregistre la vente comme
  /// [cible] (Proforma, BC, BL ou Facture), déjà validée. Retourne l'id du
  /// document créé, ou null en cas d'échec (voir [DocumentFormState.error]).
  Future<int?> enregistrerSous(DocumentType cible) async {
    if (state.estSaisieSage) {
      // La vente est déjà une facture enregistrée : on l'imprime telle
      // quelle, ou on la remplace par la pièce choisie.
      if (!await enregistrerMaintenant()) return null;
      final id = state.factureId;
      if (id == null || cible == DocumentType.facture) return id;
      try {
        final nouveau = await _repo.remplacerVenteParPiece(
          id,
          _construireInput(state, cible),
          userId: _session?.id ?? 0,
          userNom: _session?.nom ?? '',
        );
        _autoActif = false;
        return nouveau;
      } catch (e) {
        _majSiActif((s) => s.copyWith(error: e.toString()));
        return null;
      }
    }
    if (!state.estVenteComptoirDirecte) return null;
    await sauvegarder(sous: cible);
    return state.error == null ? state.documentCreeeId : null;
  }

  /// Enregistre le formulaire. [sous] n'est utilisé que pour une vente
  /// comptoir : Facture = vente habituelle ; Proforma / BC / BL = document
  /// créé directement validé (sans paiement).
  Future<void> sauvegarder({DocumentType? sous}) async {
    if (!state.peutEnregistrer) return;
    if (state.estSaisieSage) {
      // Facture façon Sage : déjà enregistrée au fil de la saisie.
      await enregistrerMaintenant();
      return;
    }
    final cible =
        state.estVenteComptoirDirecte && sous != null ? sous : state.type;

    // Validation du taux de TVA
    if (state.appliquerTva) {
      if (state.tvaGlobalePct < 0) {
        state = state.copyWith(
          error: 'Le taux de TVA ne peut pas être négatif.',
        );
        return;
      }
      if (state.tvaGlobalePct > 100) {
        state = state.copyWith(
          error: 'Le taux de TVA ne peut pas dépasser 100 %.',
        );
        return;
      }
    }

    state = state.copyWith(isLoading: true, clearError: true);

    try {
      final session = _ref.read(sessionProvider);
      final repo = _ref.read(commercialDocumentRepositoryProvider);

      // Injecter le taux TVA global dans chaque ligne avant l'enregistrement
      // afin que le repository calcule des totaux cohérents.
      final tauxPourLignes = state.appliquerTva ? state.tvaGlobalePct : 0.0;
      final lignesAvecTva = state.lignes
          .map((l) => l.input.copyWith(tauxTva: tauxPourLignes))
          .toList();

      final input = DocumentInput(
        type: cible,
        storeId: state.storeId!,
        clientId: state.clientId,
        dateDocument: state.dateDocument,
        remiseGlobalePct: state.remiseGlobalePct,
        lignes: lignesAvecTva,
        notes: state.notes,
        referenceExterne: state.referenceExterne,
        conditionsReglement: state.conditionsReglement,
        createdById: session?.id,
        createdByNom: session?.nom,
      );

      if (state.estVenteComptoirDirecte && cible != DocumentType.facture) {
        final id = await repo.creerValide(
          input,
          userId: session?.id ?? 0,
          userNom: session?.nom ?? '',
        );
        state = state.copyWith(
            isLoading: false, documentCreeeId: id, typeCree: cible);
      } else if (state.estVenteComptoirDirecte) {
        final id = await repo.creerVenteRapide(
          input,
          montantPayeInitial: state.montantPayeInitial,
          modePaiementInitial: state.modePaiementInitial,
          userId: session?.id ?? 0,
          userNom: session?.nom ?? '',
        );
        state = state.copyWith(isLoading: false, documentCreeeId: id);
      } else if (state.editDocumentId == null) {
        final id = await repo.creer(input);
        state = state.copyWith(isLoading: false, documentCreeeId: id);
      } else if (state.estModificationVente) {
        final aRendre = await repo.modifierVente(
          state.editDocumentId!,
          input,
          userId: session?.id ?? 0,
          userNom: session?.nom ?? '',
        );
        state = state.copyWith(
          isLoading: false,
          montantARendre: aRendre,
          documentCreeeId: state.editDocumentId,
        );
      } else {
        await repo.mettreAJourLignes(
          state.editDocumentId!,
          input.lignes,
          '',
        );
        state = state.copyWith(
            isLoading: false, documentCreeeId: state.editDocumentId);
      }
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }
}

// ── Provider factory ─────────────────────────────────────────────────────────

/// Fournit un [DocumentFormNotifier] pour un type donné.
/// Paramètre : (DocumentType, int? editId) — utiliser un record.
final documentFormProvider = StateNotifierProvider.autoDispose
    .family<DocumentFormNotifier, DocumentFormState, (DocumentType, int?)>(
  (ref, params) {
    final (type, editId) = params;
    return DocumentFormNotifier(ref, type, editDocumentId: editId);
  },
);

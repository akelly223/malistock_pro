import 'package:collection/collection.dart';
import 'package:drift/drift.dart';
import '../local/database.dart';
import '../../domain/entities/commercial_document.dart';
import '../../domain/entities/document_type.dart';
import '../../domain/entities/document_input.dart';
import '../../domain/repositories/commercial_document_repository.dart';
import '../../domain/exceptions/document_verrouille_exception.dart';
import '../../domain/exceptions/stock_insuffisant_exception.dart';
import '../../domain/entities/caisse.dart';
import 'caisse_repository.dart';
import '../../core/services/tva_calculation_service.dart';
import '../../core/services/stock_impact_service.dart';
import '../../core/services/document_transformation_service.dart';

class CommercialDocumentRepositoryImpl implements CommercialDocumentRepository {
  final AppDatabase _db;
  final _tva = const TVACalculationService();
  final _transformRules = const DocumentTransformationService();
  late final StockImpactService _stock;
  late final CaisseRepository _caisse;

  CommercialDocumentRepositoryImpl(this._db) {
    _stock = StockImpactService(_db);
    _caisse = CaisseRepository(_db);
  }

  // ── Mapping Drift → Entity ────────────────────────────────────────────────

  DocumentLigneEntity _toLigneEntity(DocumentLine l) => DocumentLigneEntity(
        id: l.id,
        documentId: l.documentId,
        articleId: l.articleId,
        articleCode: l.articleCode,
        articleNom: l.articleNom,
        quantite: l.quantite,
        prixUnitaireHt: l.prixUnitaireHt,
        tauxTva: l.tauxTva,
        remiseLignePct: l.remiseLignePct,
        totalHt: l.totalHt,
        montantTva: l.montantTva,
        totalTtc: l.totalTtc,
        position: l.position,
        notesLigne: l.notesLigne,
      );

  /// Conditionnements des lignes (colonnes hors schéma Drift, v27) :
  /// ligneId → (libellé, facteur), pour les seules lignes vendues par lot.
  Future<Map<int, (String, double)>> _conditionnementsLignes(
      List<int> idsDocuments) async {
    final resultat = <int, (String, double)>{};
    for (final ids in idsDocuments.slices(500)) {
      final rows = await _db.customSelect(
        'SELECT id, conditionnement, facteur_conditionnement '
        'FROM document_lines WHERE conditionnement IS NOT NULL '
        'AND document_id IN (${List.filled(ids.length, '?').join(',')})',
        variables: [for (final id in ids) Variable.withInt(id)],
      ).get();
      for (final r in rows) {
        resultat[r.read<int>('id')] = (
          r.read<String>('conditionnement'),
          r.readNullable<double>('facteur_conditionnement') ?? 1,
        );
      }
    }
    return resultat;
  }

  /// Enregistre le conditionnement des lignes vendues par lot, retrouvées
  /// par leur position dans le document [docId].
  Future<void> _enregistrerConditionnements(
      int docId, Iterable<(int, String?, double)> lignes) async {
    for (final (position, libelle, facteur) in lignes) {
      if (libelle == null) continue;
      await _db.customStatement(
        'UPDATE document_lines SET conditionnement = ?, '
        'facteur_conditionnement = ? WHERE document_id = ? AND position = ?',
        [libelle, facteur, docId, position],
      );
    }
  }

  Future<void> _enregistrerConditionnementsInputs(
          int docId, List<DocumentLigneInput> lignes) =>
      _enregistrerConditionnements(docId, [
        for (var i = 0; i < lignes.length; i++)
          (i, lignes[i].conditionnement, lignes[i].facteurConditionnement),
      ]);

  DocumentPaiementEntity _toPaiementEntity(DocumentPayment p) =>
      DocumentPaiementEntity(
        id: p.id,
        documentId: p.documentId,
        montant: p.montant,
        datePaiement: p.datePaiement,
        modePaiement: p.modePaiement,
        reference: p.reference,
        avoirDocumentId: p.avoirDocumentId,
        createdByNom: p.createdByNom,
        dateCreation: p.dateCreation,
      );

  Future<DocumentEntity> _toEntity(CommercialDocument doc) async =>
      (await _toEntities([doc])).single;

  /// Convertit une liste en chargeant lignes, paiements, clients et
  /// magasins en une fois. Une requête par document passerait inaperçue
  /// en local, mais prendrait plusieurs secondes sur un poste vendeur où
  /// chacune traverse le réseau.
  Future<List<DocumentEntity>> _toEntities(
      List<CommercialDocument> docs) async {
    final lignes = <int, List<DocumentLine>>{};
    final conditionnements =
        await _conditionnementsLignes(docs.map((d) => d.id).toList());
    final paiements = <int, List<DocumentPayment>>{};
    final clients = <int, Client>{};
    final magasins = <int, Store>{};

    for (final ids in docs.map((d) => d.id).slices(500)) {
      final lignesLues = await (_db.select(_db.documentLines)
            ..where((l) => l.documentId.isIn(ids))
            ..orderBy([(l) => OrderingTerm.asc(l.position)]))
          .get();
      for (final l in lignesLues) {
        (lignes[l.documentId] ??= []).add(l);
      }
      final paiementsLus = await (_db.select(_db.documentPayments)
            ..where((p) => p.documentId.isIn(ids))
            ..orderBy([(p) => OrderingTerm.asc(p.datePaiement)]))
          .get();
      for (final p in paiementsLus) {
        (paiements[p.documentId] ??= []).add(p);
      }
    }
    final idsClients = docs.map((d) => d.clientId).nonNulls.toSet();
    for (final ids in idsClients.slices(500)) {
      for (final c in await (_db.select(_db.clients)
            ..where((c) => c.id.isIn(ids)))
          .get()) {
        clients[c.id] = c;
      }
    }
    if (docs.isNotEmpty) {
      for (final s in await _db.select(_db.stores).get()) {
        magasins[s.id] = s;
      }
    }
    return [
      for (final d in docs)
        _assembler(d, lignes[d.id] ?? const [], paiements[d.id] ?? const [],
            clients[d.clientId], magasins[d.storeId], conditionnements),
    ];
  }

  DocumentEntity _assembler(
    CommercialDocument doc,
    List<DocumentLine> ligneRows,
    List<DocumentPayment> paiementRows,
    Client? client,
    Store? store,
    Map<int, (String, double)> conditionnements,
  ) {
    final clientNom = client?.nom;
    final clientNif = client?.nif;

    return DocumentEntity(
      id: doc.id,
      numero: doc.numero,
      type: DocumentType.fromCode(doc.type),
      statut: DocumentStatut.fromCode(doc.statut),
      clientId: doc.clientId,
      clientNom: clientNom,
      clientNif: clientNif,
      storeId: doc.storeId,
      storeNom: store?.nom,
      dateDocument: doc.dateDocument,
      dateCreation: doc.dateCreation,
      dateModification: doc.dateModification,
      dateValidation: doc.dateValidation,
      dateEcheance: doc.dateEcheance,
      createdById: doc.createdById,
      createdByNom: doc.createdByNom,
      totalHt: doc.totalHt,
      totalTva: doc.totalTva,
      totalTtc: doc.totalTtc,
      remiseGlobalePct: doc.remiseGlobalePct,
      montantPaye: doc.montantPaye,
      statutPaiement: doc.statutPaiement,
      parentDocumentId: doc.parentDocumentId,
      notes: doc.notes,
      referenceExterne: doc.referenceExterne,
      conditionsReglement: doc.conditionsReglement,
      lignes: [
        for (final l in ligneRows)
          _toLigneEntity(l).avecConditionnement(
              conditionnements[l.id]?.$1, conditionnements[l.id]?.$2),
      ],
      paiements: paiementRows.map(_toPaiementEntity).toList(),
    );
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  DocumentLinesCompanion _ligneInputToCompanion(
    DocumentLigneInput input,
    int position,
  ) {
    final totaux = _tva.calculerLigne(
      quantite: input.quantite,
      prixUnitaireHt: input.prixUnitaireHt,
      tauxTva: input.tauxTva,
      remiseLignePct: input.remiseLignePct,
    );
    return DocumentLinesCompanion.insert(
      documentId: 0, // remplacé par le DAO
      articleId: input.articleId,
      articleCode: input.articleCode,
      articleNom: input.articleNom,
      quantite: input.quantite,
      prixUnitaireHt: input.prixUnitaireHt,
      tauxTva: Value(input.tauxTva),
      remiseLignePct: Value(input.remiseLignePct),
      totalHt: Value(totaux.totalHt),
      montantTva: Value(totaux.montantTva),
      totalTtc: Value(totaux.totalTtc),
      position: Value(position),
      notesLigne: Value(input.notesLigne),
    );
  }

  /// Calcule les totaux du document à partir de ses lignes et de la remise.
  ({double ht, double tva, double ttc}) _calculerTotaux(
    List<DocumentLigneInput> lignes,
    double remiseGlobalePct,
  ) {
    final totauxLignes = lignes.map((l) => _tva.calculerLigne(
          quantite: l.quantite,
          prixUnitaireHt: l.prixUnitaireHt,
          tauxTva: l.tauxTva,
          remiseLignePct: l.remiseLignePct,
        ));
    final doc = _tva.calculerDocument(
      lignes: totauxLignes.toList(),
      remiseGlobalePct: remiseGlobalePct,
    );
    return (ht: doc.totalHt, tva: doc.totalTva, ttc: doc.totalTtc);
  }

  Future<void> _ajouterHistorique({
    required int documentId,
    required String action,
    String? ancienStatut,
    String? nouveauStatut,
    String? description,
    required int userId,
    required String userNom,
  }) =>
      _db.commercialDocumentsDao.ajouterHistorique(
        DocumentHistoriesCompanion.insert(
          documentId: documentId,
          action: action,
          ancienStatut: Value(ancienStatut),
          nouveauStatut: Value(nouveauStatut),
          description: Value(description),
          userId: Value(userId),
          userNom: Value(userNom),
        ),
      );

  // ── Lecture ───────────────────────────────────────────────────────────────

  @override
  Future<List<DocumentEntity>> getParType(DocumentType type) async {
    return _toEntities(await _db.commercialDocumentsDao.getParType(type.code));
  }

  @override
  Future<List<DocumentEntity>> getVentes() async {
    return _toEntities(await _db.commercialDocumentsDao.getVentes());
  }

  @override
  Future<List<DocumentEntity>> getParTypeEtStatut(
      DocumentType type, DocumentStatut statut) async {
    final rows = await _db.commercialDocumentsDao
        .getParTypeEtStatut(type.code, statut.code);
    return _toEntities(rows);
  }

  @override
  Future<DocumentEntity?> getParId(int id) async {
    final row = await _db.commercialDocumentsDao.getParId(id);
    return row == null ? null : _toEntity(row);
  }

  @override
  Future<List<DocumentEntity>> getParClient(int clientId) async {
    return _toEntities(await _db.commercialDocumentsDao.getParClient(clientId));
  }

  @override
  Future<List<DocumentEntity>> getEnfants(int parentId) async {
    return _toEntities(await _db.commercialDocumentsDao.getEnfants(parentId));
  }

  // ── Création ──────────────────────────────────────────────────────────────

  @override
  Future<int> creer(DocumentInput input) async {
    return _db.transaction(() async {
      final numero = await _db.commercialDocumentsDao
          .genererProchainNumero(input.type.prefixeNumero);
      final totaux = _calculerTotaux(input.lignes, input.remiseGlobalePct);

      final docId = await _db.commercialDocumentsDao.creerAvecLignes(
        CommercialDocumentsCompanion.insert(
          numero: numero,
          type: input.type.code,
          storeId: input.storeId,
          clientId: Value(input.clientId),
          dateDocument: input.dateDocument,
          createdById: Value(input.createdById),
          createdByNom: Value(input.createdByNom),
          totalHt: Value(totaux.ht),
          totalTva: Value(totaux.tva),
          totalTtc: Value(totaux.ttc),
          remiseGlobalePct: Value(input.remiseGlobalePct),
          parentDocumentId: Value(input.parentDocumentId),
          notes: Value(input.notes),
          referenceExterne: Value(input.referenceExterne),
          conditionsReglement: Value(input.conditionsReglement),
        ),
        input.lignes
            .asMap()
            .entries
            .map((e) => _ligneInputToCompanion(e.value, e.key))
            .toList(),
      );
      await _enregistrerConditionnementsInputs(docId, input.lignes);

      if (input.createdById != null) {
        await _ajouterHistorique(
          documentId: docId,
          action: 'cree',
          nouveauStatut: DocumentStatut.brouillon.code,
          description: '${input.type.libelle} $numero créé',
          userId: input.createdById!,
          userNom: input.createdByNom ?? '',
        );
      }
      return docId;
    });
  }

  /// Vérifie la disponibilité du stock pour chaque article avant toute
  /// écriture, en regroupant les quantités par article (cas où le même
  /// article apparaît sur plusieurs lignes).
  Future<void> _verifierStockDisponible(DocumentInput input) async {
    final quantitesParArticle = <int, double>{};
    for (final ligne in input.lignes) {
      quantitesParArticle[ligne.articleId] =
          (quantitesParArticle[ligne.articleId] ?? 0) + ligne.quantite;
    }
    for (final entry in quantitesParArticle.entries) {
      final stockDisponible = await _db.articlesDao
          .getStockForArticleInStore(entry.key, input.storeId);
      if (stockDisponible < entry.value) {
        final ligne = input.lignes.firstWhere((l) => l.articleId == entry.key);
        throw StockInsuffisantException(
          articleNom: ligne.articleNom,
          stockDisponible: stockDisponible,
          quantiteDemandee: entry.value,
        );
      }
    }
  }

  /// Crée un document directement validé (écran de vente → « Imprimer… »).
  /// Pour un BL, vérifie le stock avant et le fait sortir à la validation.
  @override
  Future<int> creerValide(
    DocumentInput input, {
    required int userId,
    required String userNom,
  }) async {
    return _db.transaction(() async {
      if (input.type.estSortieStock) {
        await _verifierStockDisponible(input);
      }
      final id = await creer(input);
      await valider(id, userId: userId, userNom: userNom);
      return id;
    });
  }

  /// Vente comptoir : crée le document déjà validé, décrémente le stock
  /// et enregistre le paiement initial en une seule transaction. Voir
  /// la documentation de l'interface pour les règles de non-régression
  /// (chaîne documentaire, double décrément).
  @override
  Future<int> creerVenteRapide(
    DocumentInput input, {
    required double montantPayeInitial,
    String? modePaiementInitial,
    required int userId,
    required String userNom,
  }) async {
    return _db.transaction(() async {
      await _verifierStockDisponible(input);

      final numero = await _db.commercialDocumentsDao
          .genererProchainNumero(input.type.prefixeNumero);
      final totaux = _calculerTotaux(input.lignes, input.remiseGlobalePct);
      final now = DateTime.now();

      final docId = await _db.commercialDocumentsDao.creerAvecLignes(
        CommercialDocumentsCompanion.insert(
          numero: numero,
          type: input.type.code,
          storeId: input.storeId,
          clientId: Value(input.clientId),
          dateDocument: input.dateDocument,
          createdById: Value(input.createdById),
          createdByNom: Value(input.createdByNom),
          totalHt: Value(totaux.ht),
          totalTva: Value(totaux.tva),
          totalTtc: Value(totaux.ttc),
          remiseGlobalePct: Value(input.remiseGlobalePct),
          parentDocumentId: Value(input.parentDocumentId),
          notes: Value(input.notes),
          referenceExterne: Value(input.referenceExterne),
          conditionsReglement: Value(input.conditionsReglement),
        ),
        input.lignes
            .asMap()
            .entries
            .map((e) => _ligneInputToCompanion(e.value, e.key))
            .toList(),
      );
      await _enregistrerConditionnementsInputs(docId, input.lignes);

      // Une vente comptoir n'a pas de brouillon intermédiaire : elle est

      // créée directement validée.
      await _db.commercialDocumentsDao.mettreAJourStatut(
        docId,
        DocumentStatut.valide.code,
        dateValidation: now,
      );

      await _ajouterHistorique(
        documentId: docId,
        action: 'cree',
        nouveauStatut: DocumentStatut.brouillon.code,
        description: '${input.type.libelle} $numero créé',
        userId: userId,
        userNom: userNom,
      );
      await _ajouterHistorique(
        documentId: docId,
        action: 'valide',
        ancienStatut: DocumentStatut.brouillon.code,
        nouveauStatut: DocumentStatut.valide.code,
        description: '$numero validé (vente comptoir)',
        userId: userId,
        userNom: userNom,
      );

      // Décrémente le stock immédiatement : une vente comptoir directe n'a
      // pas de Bon de Livraison en amont. Si ce document provient d'une
      // transformation (parentDocumentId non nul), le stock a déjà été
      // décrémenté par le document source — pas de double décrément.
      if (input.parentDocumentId == null) {
        for (final ligne in input.lignes) {
          await _db.articlesDao.adjustStock(
            articleId: ligne.articleId,
            storeId: input.storeId,
            delta: -ligne.quantite,
          );
          await _db.stockDao.createMovement(StockMovementsCompanion.insert(
            articleId: ligne.articleId,
            storeId: input.storeId,
            typeMouvement: 'sortie',
            quantite: ligne.quantite,
            reference: Value(numero),
            userId: userId,
          ));
        }
      }

      // Enregistre le paiement initial (s'il y en a un) puis calcule le
      // statut de paiement (payé / partiel / non_payé). Un reçu ne se
      // justifie que si la vente reste débitrice après ce paiement : payée
      // intégralement dès la vente, la facture suffit comme preuve et
      // aucun reçu n'est créé.
      final resteApresPaiementInitial = totaux.ttc - montantPayeInitial;
      if (montantPayeInitial > 0 && modePaiementInitial != null) {
        if (resteApresPaiementInitial > 0.01) {
          final numeroRecu =
              await _db.documentCountersDao.genererProchainNumero('REC');
          await _db.commercialDocumentsDao.ajouterPaiement(
            DocumentPaymentsCompanion.insert(
              documentId: docId,
              montant: montantPayeInitial,
              datePaiement: now,
              modePaiement: Value(modePaiementInitial),
              createdById: Value(userId),
              createdByNom: Value(userNom),
              numeroRecu: Value(numeroRecu),
            ),
          );
        }
        await _ajouterHistorique(
          documentId: docId,
          action: 'paiement_ajoute',
          description: 'Paiement ${montantPayeInitial.toStringAsFixed(0)} '
              'FCFA ($modePaiementInitial)',
          userId: userId,
          userNom: userNom,
        );
      }
      await _db.commercialDocumentsDao
          .mettreAJourMontantPaye(docId, montantPayeInitial, totaux.ttc);
      await _caisse.encaisser(
        userId: userId,
        // Au-delà du total, c'est la monnaie rendue au client.
        montant:
            montantPayeInitial < totaux.ttc ? montantPayeInitial : totaux.ttc,
        mode: modePaiementInitial,
        numero: numero,
        type: TypeMouvementCaisse.vente,
      );

      return docId;
    });
  }

  @override
  Future<void> mettreAJourLignes(
    int docId,
    List<DocumentLigneInput> lignes,
    String numero,
  ) async {
    final doc = await _db.commercialDocumentsDao.getParId(docId);
    if (doc == null) throw Exception('Document $docId non trouvé');
    if (doc.statut != DocumentStatut.brouillon.code) {
      throw DocumentVerrouillException(numero: doc.numero, statut: doc.statut);
    }

    await _db.transaction(() async {
      // Supprime les anciennes lignes (CASCADE depuis le document)
      await _db.customStatement(
          'DELETE FROM document_lines WHERE document_id = ?', [docId]);

      // Insère les nouvelles lignes
      for (var i = 0; i < lignes.length; i++) {
        await _db.into(_db.documentLines).insert(
              _ligneInputToCompanion(lignes[i], i)
                  .copyWith(documentId: Value(docId)),
            );
      }
      await _enregistrerConditionnementsInputs(docId, lignes);

      // Recalcule les totaux
      final totaux = _calculerTotaux(lignes, doc.remiseGlobalePct);
      await _db.commercialDocumentsDao.mettreAJourTotaux(
        docId,
        totalHt: totaux.ht,
        totalTva: totaux.tva,
        totalTtc: totaux.ttc,
      );
    });
  }

  @override
  Future<double> modifierVente(
    int docId,
    DocumentInput input, {
    required int userId,
    required String userNom,
  }) async {
    // Lecture DANS la transaction, ici et plus bas : un autre poste peut
    // modifier ou encaisser la même vente au même moment.
    return _db.transaction(() async {
      final row = await _db.commercialDocumentsDao.getParId(docId);
      if (row == null) throw Exception('Document $docId non trouvé');
      final avant = await _toEntity(row);
      if (!avant.estVenteModifiable) {
        throw DocumentVerrouillException(
            numero: row.numero, statut: row.statut);
      }
      if (input.lignes.isEmpty) {
        throw Exception('Une vente doit contenir au moins un article');
      }

      // ── Différence de quantité par article (nouveau − ancien) ──────────
      final deltas = <int, double>{};
      for (final l in avant.lignes) {
        deltas[l.articleId] = (deltas[l.articleId] ?? 0) - l.quantite;
      }
      for (final l in input.lignes) {
        deltas[l.articleId] = (deltas[l.articleId] ?? 0) + l.quantite;
      }

      // Vérifie le stock avant toute écriture pour les quantités ajoutées.
      for (final entry in deltas.entries) {
        if (entry.value <= 0) continue;
        final dispo = await _db.articlesDao
            .getStockForArticleInStore(entry.key, row.storeId);
        if (dispo < entry.value) {
          final ligne =
              input.lignes.firstWhere((l) => l.articleId == entry.key);
          throw StockInsuffisantException(
            articleNom: ligne.articleNom,
            stockDisponible: dispo,
            quantiteDemandee: entry.value,
          );
        }
      }

      // Ajuste le stock. Référence = numéro de la vente, comme les sorties
      // d'origine, pour que l'annulation reverse le solde net.
      for (final entry in deltas.entries) {
        final delta = entry.value;
        if (delta.abs() < 1e-9) continue;
        await _db.articlesDao.adjustStock(
          articleId: entry.key,
          storeId: row.storeId,
          delta: -delta,
        );
        await _db.stockDao.createMovement(StockMovementsCompanion.insert(
          articleId: entry.key,
          storeId: row.storeId,
          typeMouvement: delta > 0 ? 'sortie' : 'entree',
          quantite: delta.abs(),
          reference: Value(row.numero),
          userId: userId,
        ));
      }

      // ── Remplace les lignes et recalcule les totaux ───────────────────
      await _db.customStatement(
          'DELETE FROM document_lines WHERE document_id = ?', [docId]);
      for (var i = 0; i < input.lignes.length; i++) {
        await _db.into(_db.documentLines).insert(
              _ligneInputToCompanion(input.lignes[i], i)
                  .copyWith(documentId: Value(docId)),
            );
      }
      await _enregistrerConditionnementsInputs(docId, input.lignes);
      final totaux = _calculerTotaux(input.lignes, input.remiseGlobalePct);
      await _db.commercialDocumentsDao.mettreAJourTotaux(
        docId,
        totalHt: totaux.ht,
        totalTva: totaux.tva,
        totalTtc: totaux.ttc,
      );
      await _db.commercialDocumentsDao.mettreAJourEntete(
        docId,
        clientId: input.clientId,
        remiseGlobalePct: input.remiseGlobalePct,
        notes: input.notes,
        referenceExterne: input.referenceExterne,
        conditionsReglement: input.conditionsReglement,
      );

      // ── Montant payé : on rend le trop-perçu au client ────────────────
      var montantPaye = row.montantPaye;
      var aRendre = 0.0;
      if (montantPaye > totaux.ttc + 0.01) {
        aRendre = montantPaye - totaux.ttc;
        montantPaye = totaux.ttc;
      }
      await _db.commercialDocumentsDao
          .mettreAJourMontantPaye(docId, montantPaye, totaux.ttc);
      await _caisse.rembourser(
        userId: userId,
        montant: aRendre,
        numero: row.numero,
        type: TypeMouvementCaisse.remboursement,
      );

      await _ajouterHistorique(
        documentId: docId,
        action: 'modifie',
        description: '${row.numero} modifiée (total '
            '${row.totalTtc.toStringAsFixed(0)} → '
            '${totaux.ttc.toStringAsFixed(0)} FCFA'
            '${aRendre > 0 ? ', ${aRendre.toStringAsFixed(0)} FCFA rendus au client' : ''})',
        userId: userId,
        userNom: userNom,
      );

      return aRendre;
    });
  }

  // ── Cycle de vie ──────────────────────────────────────────────────────────

  @override
  Future<void> valider(int id,
      {required int userId, required String userNom}) async {
    await _db.transaction(() async {
      final row = await _db.commercialDocumentsDao.getParId(id);
      if (row == null) throw Exception('Document $id non trouvé');
      if (row.statut != DocumentStatut.brouillon.code) {
        throw DocumentVerrouillException(
            numero: row.numero, statut: row.statut);
      }

      final now = DateTime.now();
      await _db.commercialDocumentsDao.mettreAJourStatut(
        id,
        DocumentStatut.valide.code,
        dateValidation: now,
      );

      await _ajouterHistorique(
        documentId: id,
        action: 'valide',
        ancienStatut: DocumentStatut.brouillon.code,
        nouveauStatut: DocumentStatut.valide.code,
        description: '${row.numero} validé',
        userId: userId,
        userNom: userNom,
      );

      // Impact stock pour BL et BR — dans la même transaction.
      final type = DocumentType.fromCode(row.type);
      if (type.impacteStockValidation) {
        final entity = await _toEntity(row);
        if (type.estSortieStock) {
          await _stock.appliquerSortieBonLivraison(entity, userId);
        } else {
          await _stock.appliquerEntreeBonRetour(entity, userId);
        }
      }
    });
  }

  @override
  Future<void> annuler(int id,
      {required int userId,
      required String userNom,
      required String motif}) async {
    await _db.transaction(() async {
      final row = await _db.commercialDocumentsDao.getParId(id);
      if (row == null) throw Exception('Document $id non trouvé');
      if (row.statut == DocumentStatut.annule.code) {
        throw DocumentVerrouillException(
            numero: row.numero, statut: row.statut);
      }

      // Si BL validé annulé → reverse le stock.
      final type = DocumentType.fromCode(row.type);
      if (row.statut == DocumentStatut.valide.code) {
        final entity = await _toEntity(row);
        if (type.impacteStockValidation) {
          if (type.estSortieStock) {
            await _stock.reverserSortieBonLivraison(entity, userId);
          }
          // BR annulé avant de créer un avoir : pas de reverse (rare)
        } else {
          // Vente comptoir directe (creerVenteRapide) : le stock peut
          // avoir été décrémenté à la création, sans passer par un BL.
          await _stock.reverserVenteDirecte(entity, userId);
        }
      }

      await _db.commercialDocumentsDao
          .mettreAJourStatut(id, DocumentStatut.annule.code);
      if (type == DocumentType.facture ||
          type == DocumentType.factureComptabilisee) {
        await _caisse.rembourser(
          userId: userId,
          montant:
              row.montantPaye < row.totalTtc ? row.montantPaye : row.totalTtc,
          numero: row.numero,
          type: TypeMouvementCaisse.annulation,
        );
      }

      await _ajouterHistorique(
        documentId: id,
        action: 'annule',
        ancienStatut: row.statut,
        nouveauStatut: DocumentStatut.annule.code,
        description: 'Annulé — $motif',
        userId: userId,
        userNom: userNom,
      );
    });
  }

  @override
  Future<double> reglerVente(
    int docId, {
    required double montantRecu,
    required String modePaiement,
    required int userId,
    required String userNom,
  }) async {
    return _db.transaction(() async {
      final row = await _db.commercialDocumentsDao.getParId(docId);
      if (row == null) throw Exception('Document $docId non trouvé');
      final reste = row.totalTtc - row.montantPaye;
      if (reste <= 0.01) {
        throw Exception('${row.numero} est déjà entièrement réglée');
      }
      if (montantRecu <= 0) throw Exception('Montant invalide');
      final encaisse = montantRecu < reste ? montantRecu : reste;
      final aRendre = montantRecu - encaisse;

      final comptant = row.montantPaye <= 0.01 && encaisse >= reste - 0.01;
      if (!comptant) {
        await enregistrerPaiement(
          docId,
          DocumentPaiementInput(
            montant: encaisse,
            datePaiement: DateTime.now(),
            modePaiement: modePaiement,
          ),
          userId: userId,
          userNom: userNom,
        );
        return aRendre;
      }

      // Vente payée comptant en une fois : même traitement qu'un paiement
      // intégral saisi à la création (la facture suffit, pas de reçu).
      await _db.commercialDocumentsDao
          .mettreAJourMontantPaye(docId, row.totalTtc, row.totalTtc);
      await _caisse.encaisser(
        userId: userId,
        montant: encaisse,
        mode: modePaiement,
        numero: row.numero,
        type: TypeMouvementCaisse.vente,
      );
      await _ajouterHistorique(
        documentId: docId,
        action: 'paiement_ajoute',
        description:
            'Paiement ${encaisse.toStringAsFixed(0)} FCFA ($modePaiement)',
        userId: userId,
        userNom: userNom,
      );
      return aRendre;
    });
  }

  @override
  Future<int> remplacerVenteParPiece(
    int factureId,
    DocumentInput input, {
    required int userId,
    required String userNom,
  }) async {
    return _db.transaction(() async {
      final row = await _db.commercialDocumentsDao.getParId(factureId);
      if (row == null) throw Exception('Document $factureId non trouvé');
      if (row.montantPaye > 0.01) {
        throw Exception('${row.numero} a déjà reçu un règlement : '
            'imprimez-la comme facture.');
      }
      await annuler(
        factureId,
        userId: userId,
        userNom: userNom,
        motif: 'enregistrée comme ${input.type.libelle}',
      );
      return creerValide(input, userId: userId, userNom: userNom);
    });
  }

  @override
  Future<void> comptabiliser(int id,
      {required int userId, required String userNom}) async {
    await _db.transaction(() async {
      final row = await _db.commercialDocumentsDao.getParId(id);
      if (row == null) throw Exception('Document $id non trouvé');

      final type = DocumentType.fromCode(row.type);
      if (type != DocumentType.facture ||
          row.statut != DocumentStatut.valide.code) {
        throw Exception('Seule une facture validée peut être comptabilisée');
      }

      // Changement de TYPE uniquement (pas de statut) : la facture
      // comptabilisée reste le même document — numéro, montant payé,
      // paiements, client et lignes ne sont pas touchés.
      await _db.commercialDocumentsDao
          .mettreAJourType(id, DocumentType.factureComptabilisee.code);

      await _ajouterHistorique(
        documentId: id,
        action: 'comptabilise',
        description: '${row.numero} comptabilisé',
        userId: userId,
        userNom: userNom,
      );
    });
  }

  // ── Transformation ────────────────────────────────────────────────────────

  @override
  Future<DocumentEntity> transformer({
    required int sourceId,
    required DocumentType cibleType,
    required int userId,
    required String userNom,
    Map<int, double>? quantitesParLigneId,
  }) async {
    return _db.transaction(() async {
      final sourceRow = await _db.commercialDocumentsDao.getParId(sourceId);
      if (sourceRow == null) throw Exception('Document $sourceId non trouvé');

      final sourceEntity = await _toEntity(sourceRow);

      // Validation des règles métier (lève TransformationImpossibleException
      // si KO)
      _transformRules.validerTransformation(sourceEntity, cibleType);

      final estPartielle =
          _transformRules.estPartielle(sourceEntity, quantitesParLigneId);

      // ── Génère le numéro de la pièce cible ───────────────────────────────
      final numeroCible = await _db.commercialDocumentsDao
          .genererProchainNumero(cibleType.prefixeNumero);

      // ── Calcule les lignes cibles (avec quantités éventuellement réduites)
      final lignesCibles = sourceEntity.lignes.map((l) {
        final qte = quantitesParLigneId?[l.id] ?? l.quantite;
        final t = _tva.calculerLigne(
          quantite: qte,
          prixUnitaireHt: l.prixUnitaireHt,
          tauxTva: l.tauxTva,
          remiseLignePct: l.remiseLignePct,
        );
        return DocumentLinesCompanion.insert(
          documentId: 0,
          articleId: l.articleId,
          articleCode: l.articleCode,
          articleNom: l.articleNom,
          quantite: qte,
          prixUnitaireHt: l.prixUnitaireHt,
          tauxTva: Value(l.tauxTva),
          remiseLignePct: Value(l.remiseLignePct),
          totalHt: Value(t.totalHt),
          montantTva: Value(t.montantTva),
          totalTtc: Value(t.totalTtc),
          position: Value(l.position),
        );
      }).toList();

      // ── Totaux du document cible ──────────────────────────────────────────
      final lignesInput = sourceEntity.lignes.map((l) => DocumentLigneInput(
            articleId: l.articleId,
            articleCode: l.articleCode,
            articleNom: l.articleNom,
            quantite: quantitesParLigneId?[l.id] ?? l.quantite,
            prixUnitaireHt: l.prixUnitaireHt,
            tauxTva: l.tauxTva,
            remiseLignePct: l.remiseLignePct,
          ));
      final totaux =
          _calculerTotaux(lignesInput.toList(), sourceEntity.remiseGlobalePct);

      // ── Crée le document cible ────────────────────────────────────────────
      final cibleId = await _db.commercialDocumentsDao.creerAvecLignes(
        CommercialDocumentsCompanion.insert(
          numero: numeroCible,
          type: cibleType.code,
          statut: Value(DocumentStatut.brouillon.code),
          clientId: Value(sourceEntity.clientId),
          storeId: sourceEntity.storeId,
          dateDocument: sourceEntity.dateDocument,
          createdById: Value(userId),
          createdByNom: Value(userNom),
          totalHt: Value(totaux.ht),
          totalTva: Value(totaux.tva),
          totalTtc: Value(totaux.ttc),
          remiseGlobalePct: Value(sourceEntity.remiseGlobalePct),
          parentDocumentId: Value(sourceId),
          notes: Value(sourceEntity.notes),
          referenceExterne: Value(sourceEntity.referenceExterne),
          conditionsReglement: Value(sourceEntity.conditionsReglement),
        ),
        lignesCibles,
      );
      await _enregistrerConditionnements(cibleId, [
        for (final l in sourceEntity.lignes)
          (l.position, l.conditionnement, l.facteurConditionnement),
      ]);

      // ── Met à jour le statut source ───────────────────────────────────────
      // Partielle : la source reste 'valide' (livraison incomplète).
      if (!estPartielle) {
        await _db.commercialDocumentsDao
            .mettreAJourStatut(sourceId, DocumentStatut.transforme.code);
      }

      // ── Historique pour les deux documents ────────────────────────────────
      await _ajouterHistorique(
        documentId: sourceId,
        action: 'transforme',
        ancienStatut: DocumentStatut.valide.code,
        nouveauStatut: estPartielle
            ? DocumentStatut.valide.code
            : DocumentStatut.transforme.code,
        description: 'Transformé en ${cibleType.libelle} $numeroCible'
            '${estPartielle ? ' (livraison partielle)' : ''}',
        userId: userId,
        userNom: userNom,
      );
      await _ajouterHistorique(
        documentId: cibleId,
        action: 'cree',
        nouveauStatut: DocumentStatut.brouillon.code,
        description:
            'Créé depuis ${sourceEntity.type.libelle} ${sourceEntity.numero}',
        userId: userId,
        userNom: userNom,
      );

      final cibleRow = await _db.commercialDocumentsDao.getParId(cibleId);
      return _toEntity(cibleRow!);
    });
  }

  // ── Paiements ─────────────────────────────────────────────────────────────

  @override
  Future<void> enregistrerPaiement(
    int docId,
    DocumentPaiementInput paiement, {
    required int userId,
    required String userNom,
  }) async {
    await _db.transaction(() async {
      final row = await _db.commercialDocumentsDao.getParId(docId);
      if (row == null) throw Exception('Document $docId non trouvé');
      final reste = row.totalTtc - row.montantPaye;
      // Deux postes encaissent la même facture : le second est prévenu.
      if (reste <= 0.01) {
        throw Exception('${row.numero} est déjà entièrement réglée');
      }
      if (paiement.montant > reste + 0.01) {
        throw Exception('Il ne reste que ${reste.toStringAsFixed(0)} FCFA à '
            'payer sur ${row.numero}');
      }

      final numeroRecu =
          await _db.documentCountersDao.genererProchainNumero('REC');
      await _db.commercialDocumentsDao.ajouterPaiement(
        DocumentPaymentsCompanion.insert(
          documentId: docId,
          montant: paiement.montant,
          datePaiement: paiement.datePaiement,
          modePaiement: Value(paiement.modePaiement),
          reference: Value(paiement.reference),
          avoirDocumentId: Value(paiement.avoirDocumentId),
          createdById: Value(userId),
          createdByNom: Value(userNom),
          numeroRecu: Value(numeroRecu),
        ),
      );

      final nouveauMontantPaye = row.montantPaye + paiement.montant;
      await _db.commercialDocumentsDao
          .mettreAJourMontantPaye(docId, nouveauMontantPaye, row.totalTtc);
      // Un avoir imputé n'est pas de l'argent reçu.
      if (paiement.avoirDocumentId == null &&
          paiement.modePaiement != 'avoir') {
        await _caisse.encaisser(
          userId: userId,
          montant: paiement.montant,
          mode: paiement.modePaiement,
          numero: row.numero,
          type: TypeMouvementCaisse.encaissement,
        );
      }

      await _ajouterHistorique(
        documentId: docId,
        action: 'paiement_ajoute',
        description: 'Paiement ${paiement.montant.toStringAsFixed(0)} FCFA '
            '(${paiement.modePaiement})',
        userId: userId,
        userNom: userNom,
      );
    });
  }

  // ── TVA ───────────────────────────────────────────────────────────────────

  @override
  Future<List<TvaRateEntity>> getTauxTvaActifs() async {
    final rows = await _db.tvaRatesDao.getActifs();
    return rows
        .map((r) => TvaRateEntity(
              id: r.id,
              taux: r.taux,
              libelle: r.libelle,
              actif: r.actif,
            ))
        .toList();
  }
}

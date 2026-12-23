import 'dart:async';

import 'package:drift/drift.dart';

import 'protocole_poste.dart';

/// Opération refusée à un poste vendeur.
class AccesPosteRefuseException implements Exception {
  final String detail;
  const AccesPosteRefuseException(this.detail);
  @override
  String toString() => 'Opération réservée au PC administrateur ($detail).';
}

/// Placé sur le PC admin entre un poste vendeur et la base. Deux rôles :
///
/// 1. DROITS — masquer des boutons ne suffit pas quand la base est
///    accessible par le réseau. Écritures en liste blanche, tables de
///    gestion illisibles, prix d'achat et mots de passe remplacés avant
///    de quitter le PC admin.
/// 2. TRANSACTIONS — si un poste disparaît (câble débranché) au milieu
///    d'une vente, sa transaction resterait ouverte et bloquerait tous
///    les autres. Elle est annulée ici, à la déconnexion ou après
///    [inactiviteMax].
class GardePosteVendeur extends QueryInterceptor {
  GardePosteVendeur({
    required this.utilisateurId,
    required this.surEcriture,
    required this.surValidation,
    required this.surBlocage,
    this.inactiviteMax = const Duration(seconds: 15),
  });

  final int utilisateurId;

  /// Tables modifiées, une fois les écritures validées.
  final void Function(Set<String> tables) surEcriture;

  /// Identifiant d'une transaction qui vient d'être validée.
  final void Function(String idTransaction) surValidation;

  /// Le poste garde une transaction ouverte sans rien faire.
  final void Function() surBlocage;
  final Duration inactiviteMax;

  final Map<TransactionExecutor, _SuiviTransaction> _ouvertes = {};
  bool _ferme = false;

  /// Instruction fictive envoyée par le poste juste avant de valider,
  /// pour pouvoir demander plus tard si la validation a abouti.
  static const marqueurTransaction = '/*transaction-poste*/';

  // ── Droits ──────────────────────────────────────────────────────

  static const _tablesInterdites =
      r'purchases|purchase_items|suppliers|expenses';
  static final _lectureInterdite =
      RegExp('\\b(?:$_tablesInterdites)\\b', caseSensitive: false);

  static const _colonnesMasquees = <String, Object?>{
    'prix_achat': 0.0,
    'dernier_prix_achat': null,
    'prix_revient_unitaire': null,
    'mot_de_passe_hash': '',
  };
  static final _colonneSensible = RegExp(
      '\\b(?:${_colonnesMasquees.keys.join('|')})\\b',
      caseSensitive: false);

  /// Forme générée par Drift pour une jointure :
  /// `"articles"."prix_achat" AS "articles.prix_achat"`. Le nom de
  /// sortie reste reconnaissable, donc masquable.
  static final _colonneDrift =
      RegExp(r'"(\w+)"\."(\w+)" AS "\1\.\2"', caseSensitive: false);

  static const _insertionPermise = {
    'commercial_documents', 'document_lines', 'document_payments',
    'document_histories', 'document_counters', 'stock_movements',
    'article_stocks', 'drafts', 'quotes', 'quote_items', 'invoices',
    'invoice_items', 'payments', 'client_debts', //
    'caisse_sessions', 'caisse_mouvements',
  };
  static const _modificationPermise = {
    // document_lines : lot vendu (carton…) noté après l'insertion des
    // lignes, que le poste peut déjà ajouter et supprimer.
    'commercial_documents', 'document_lines', 'document_counters',
    'article_stocks', 'drafts',

    'quotes', 'invoices', 'client_debts', 'caisse_sessions',
  };
  static const _colonnesModifiables = {
    'articles': {'stock_total'},
    'clients': {'dette_totale'},
  };
  static const _suppressionPermise = {
    'document_lines',
    'quote_items',
    'quotes',
    'invoice_items',
    'drafts',
  };

  static final _insert = RegExp(
      r'^\s*INSERT(?:\s+OR\s+\w+)?\s+INTO\s+["`\[]?(\w+)',
      caseSensitive: false);
  static final _update = RegExp(
      r'^\s*UPDATE(?:\s+OR\s+\w+)?\s+["`\[]?(\w+)["`\]]?\s+SET\s+(.*?)(?:\s+WHERE\s+.*)?;?\s*$',
      caseSensitive: false,
      dotAll: true);
  static final _delete =
      RegExp(r'^\s*DELETE\s+FROM\s+["`\[]?(\w+)', caseSensitive: false);
  static final _select = RegExp(r'^\s*SELECT\b', caseSensitive: false);

  /// Vérifie une écriture et retourne la table concernée. Tout ce qui
  /// n'est pas reconnu est refusé.
  static String verifierEcriture(String sql) {
    final sansFin = sql.trimRight().replaceFirst(RegExp(r';$'), '');
    if (sansFin.contains(';')) {
      throw const AccesPosteRefuseException('requête multiple');
    }
    if (_lectureInterdite.hasMatch(sql) || _colonneSensible.hasMatch(sql)) {
      throw const AccesPosteRefuseException('données de gestion');
    }
    final insertion = _insert.firstMatch(sql);
    if (insertion != null) {
      final table = insertion.group(1)!.toLowerCase();
      if (_insertionPermise.contains(table)) return table;
      throw AccesPosteRefuseException('ajout dans $table');
    }
    final modification = _update.firstMatch(sql);
    if (modification != null) {
      final table = modification.group(1)!.toLowerCase();
      if (_modificationPermise.contains(table)) return table;
      final colonnes = _colonnesModifiables[table];
      final set = modification.group(2)!;
      if (colonnes != null &&
          !set.contains('(') &&
          set.split(',').every((affectation) => colonnes.contains(affectation
              .split('=')
              .first
              .replaceAll(RegExp(r'["`\[\]\s]'), '')
              .toLowerCase()))) {
        return table;
      }
      throw AccesPosteRefuseException('modification de $table');
    }
    final suppression = _delete.firstMatch(sql);
    if (suppression != null) {
      final table = suppression.group(1)!.toLowerCase();
      if (_suppressionPermise.contains(table)) return table;
      throw AccesPosteRefuseException('suppression dans $table');
    }
    throw const AccesPosteRefuseException('requête inconnue');
  }

  static void verifierLecture(String sql) {
    if (!_select.hasMatch(sql)) {
      throw const AccesPosteRefuseException('requête inconnue');
    }
    if (_lectureInterdite.hasMatch(sql)) {
      throw const AccesPosteRefuseException('données de gestion');
    }
    if (_colonneSensible.hasMatch(sql.replaceAll(_colonneDrift, ''))) {
      throw const AccesPosteRefuseException('prix d\'achat');
    }
  }

  static List<Map<String, Object?>> masquer(List<Map<String, Object?>> lignes) {
    if (lignes.isEmpty) return lignes;
    final aMasquer = {
      for (final cle in lignes.first.keys)
        if (_colonnesMasquees.containsKey(cle.split('.').last.toLowerCase()))
          cle: _colonnesMasquees[cle.split('.').last.toLowerCase()],
    };
    if (aMasquer.isEmpty) return lignes;
    return [
      for (final l in lignes) {...l, ...aMasquer}
    ];
  }

  /// Un vendeur ne remplace les lignes que de SES ventes.
  Future<void> _verifierAuteur(QueryExecutor executor, String table, String sql,
      List<Object?> args) async {
    if (table != 'document_lines') return;
    if (!RegExp(r'WHERE\s+"?document_id"?\s*=\s*\?', caseSensitive: false)
            .hasMatch(sql) ||
        args.length != 1) {
      throw const AccesPosteRefuseException('suppression de lignes de vente');
    }
    final lignes = await executor.runSelect(
        'SELECT created_by_id AS auteur FROM commercial_documents WHERE id = ?',
        args);
    if (lignes.isNotEmpty && lignes.first['auteur'] != utilisateurId) {
      throw const AccesPosteRefuseException('vente d\'un autre vendeur');
    }
  }

  static final _lotLigne = RegExp(
      r'^UPDATE document_lines SET conditionnement = \?, '
      r'facteur_conditionnement = \? WHERE document_id = \? AND position = \?$');

  /// Seule modification de ligne permise : noter le lot vendu (carton…)
  /// sur une ligne d'une vente du vendeur.
  Future<void> _verifierLotLigne(QueryExecutor executor, String table,
      String sql, List<Object?> args) async {
    if (table != 'document_lines' || !_update.hasMatch(sql)) return;
    if (!_lotLigne.hasMatch(sql.trim()) || args.length != 4) {
      throw const AccesPosteRefuseException('modification de lignes de vente');
    }
    final lignes = await executor.runSelect(
        'SELECT created_by_id AS auteur FROM commercial_documents WHERE id = ?',
        [args[2]]);
    if (lignes.isNotEmpty && lignes.first['auteur'] != utilisateurId) {
      throw const AccesPosteRefuseException('vente d\'un autre vendeur');
    }
  }

  static final _clotureCaisse =
      RegExp(r'WHERE id = \? AND date_cloture IS NULL AND user_id = \?$');

  /// Un vendeur ne clôture que sa propre caisse, encore ouverte.
  void _verifierCaisse(String table, String sql, List<Object?> args) {
    if (table != 'caisse_sessions' || !_update.hasMatch(sql)) return;
    if (!_clotureCaisse.hasMatch(sql) || args.last != utilisateurId) {
      throw const AccesPosteRefuseException('caisse d\'un autre vendeur');
    }
  }

  /// Un poste crée des ventes et des devis. Annuler une vente, ou faire un
  /// avoir ou un retour, remet du stock et sort de l'argent : admin.
  static void _verifierDocument(String table, List<Object?> args) {
    if (table != 'commercial_documents') return;
    const reserves = {
      'annule', 'avoir', 'bon_retour', 'bon_livraison', 'bon_commande',
      'preparation_livraison', //
    };
    if (args.any(reserves.contains)) {
      throw const AccesPosteRefuseException('annulation ou autre document');
    }
  }

  // ── Écritures / lectures ────────────────────────────────────────

  void _activite(QueryExecutor executor) {
    if (_ferme) {
      throw const ConnexionPosteException('Poste déconnecté.');
    }
    _ouvertes[executor]?.relancer();
  }

  void _noter(QueryExecutor executor, String table) {
    final suivi = _ouvertes[executor];
    if (suivi != null) {
      suivi.tables.add(table);
    } else {
      surEcriture({table});
    }
  }

  Future<T> _ecrire<T>(QueryExecutor executor, String sql, List<Object?> args,
      Future<T> Function() action) async {
    _activite(executor);
    final table = verifierEcriture(sql);
    _verifierDocument(table, args);
    _verifierCaisse(table, sql, args);
    if (_delete.hasMatch(sql))
      await _verifierAuteur(executor, table, sql, args);
    await _verifierLotLigne(executor, table, sql, args);
    final resultat = await action();
    _noter(executor, table);
    return resultat;
  }

  @override
  Future<int> runInsert(
          QueryExecutor executor, String statement, List<Object?> args) =>
      _ecrire(
          executor, statement, args, () => executor.runInsert(statement, args));

  @override
  Future<int> runUpdate(
          QueryExecutor executor, String statement, List<Object?> args) =>
      _ecrire(
          executor, statement, args, () => executor.runUpdate(statement, args));

  @override
  Future<int> runDelete(
          QueryExecutor executor, String statement, List<Object?> args) =>
      _ecrire(
          executor, statement, args, () => executor.runDelete(statement, args));

  @override
  Future<void> runCustom(
      QueryExecutor executor, String statement, List<Object?> args) async {
    if (statement == marqueurTransaction) {
      _activite(executor);
      _ouvertes[executor]?.id = args.single as String;
      return;
    }
    return _ecrire(
        executor, statement, args, () => executor.runCustom(statement, args));
  }

  @override
  Future<void> runBatched(
      QueryExecutor executor, BatchedStatements statements) async {
    _activite(executor);
    final tables = statements.statements.map(verifierEcriture).toSet();
    for (final a in statements.arguments) {
      final sql = statements.statements[a.statementIndex];
      final table = verifierEcriture(sql);
      _verifierDocument(table, a.arguments);
      _verifierCaisse(table, sql, a.arguments);
      if (table == 'document_lines' && _update.hasMatch(sql)) {
        throw const AccesPosteRefuseException('modification groupée');
      }
    }

    if (statements.statements.any(_delete.hasMatch)) {
      throw const AccesPosteRefuseException('suppression groupée');
    }
    await executor.runBatched(statements);
    for (final table in tables) {
      _noter(executor, table);
    }
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
      QueryExecutor executor, String statement, List<Object?> args) async {
    _activite(executor);
    verifierLecture(statement);
    return masquer(await executor.runSelect(statement, args));
  }

  // ── Transactions ────────────────────────────────────────────────

  @override
  QueryExecutor beginExclusive(QueryExecutor parent) =>
      throw const AccesPosteRefuseException('accès exclusif');

  @override
  Future<bool> ensureOpen(
      QueryExecutor executor, QueryExecutorUser user) async {
    // La base est déjà ouverte (et migrée) par le PC admin : un poste ne
    // déclenche jamais de migration.
    if (executor is! TransactionExecutor) return true;
    if (_ferme) throw const ConnexionPosteException('Poste déconnecté.');
    final resultat = await executor.ensureOpen(user);
    if (_ferme) {
      // Le poste est parti pendant qu'il attendait son tour.
      await executor.rollback();
      throw const ConnexionPosteException('Poste déconnecté.');
    }
    _ouvertes[executor] = _SuiviTransaction(inactiviteMax, surBlocage)
      ..relancer();
    return resultat;
  }

  @override
  Future<void> commitTransaction(TransactionExecutor inner) async {
    _activite(inner);
    // Retirée AVANT de valider : une déconnexion survenant maintenant ne
    // doit pas tenter d'annuler une transaction en cours de validation.
    final suivi = _ouvertes.remove(inner);
    suivi?.arreter();
    try {
      await inner.send();
    } catch (_) {
      if (suivi != null && !_ferme) _ouvertes[inner] = suivi..relancer();
      if (_ferme) await inner.rollback();
      rethrow;
    }
    if (suivi?.id != null) surValidation(suivi!.id!);
    if (suivi != null && suivi.tables.isNotEmpty) surEcriture(suivi.tables);
  }

  @override
  Future<void> rollbackTransaction(TransactionExecutor inner) {
    final suivi = _ouvertes.remove(inner);
    suivi?.arreter();
    // Déjà annulée par [fermer] : ne pas annuler deux fois.
    if (suivi == null && _ferme) return Future.value();
    return inner.rollback();
  }

  @override
  Future<void> close(QueryExecutor inner) async {
    // La base appartient au PC admin, un poste ne la ferme jamais.
  }

  /// Poste déconnecté : refuse toute suite et annule ce qui est ouvert.
  Future<void> fermer() async {
    if (_ferme) return;
    _ferme = true;
    final restantes = Map.of(_ouvertes);
    _ouvertes.clear();
    for (final MapEntry(key: transaction, value: suivi) in restantes.entries) {
      suivi.arreter();
      try {
        await transaction.rollback();
      } catch (_) {}
    }
  }
}

class _SuiviTransaction {
  _SuiviTransaction(this._delai, this._surBlocage);
  final Duration _delai;
  final void Function() _surBlocage;
  final Set<String> tables = {};
  String? id;
  Timer? _minuteur;

  void relancer() {
    _minuteur?.cancel();
    _minuteur = Timer(_delai, _surBlocage);
  }

  void arreter() => _minuteur?.cancel();
}

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'connexion_poste.dart';
import 'garde_poste_vendeur.dart';
import 'protocole_poste.dart';

/// Base de données d'un poste vendeur : chaque requête part vers le PC
/// admin. Reste valable d'une reconnexion à l'autre, si bien que les
/// repositories et les écrans ignorent totalement le réseau.
class ExecuteurPoste extends QueryExecutor {
  ExecuteurPoste(this._connexion);
  final ConnexionPoste _connexion;

  static const _perdue = ConnexionPosteException(
      'Connexion au PC admin perdue. Rien n\'a été enregistré : réessayez dès '
      'que la connexion revient.');

  @override
  SqlDialect get dialect => SqlDialect.sqlite;

  /// La base est ouverte et migrée par le PC admin.
  @override
  Future<bool> ensureOpen(QueryExecutorUser user) async => true;

  /// [relancer] : une lecture peut être refaite sans risque après une
  /// coupure, une écriture jamais.
  Future<T> _executer<T>(Future<T> Function(QueryExecutor e) action,
      {bool relancer = false}) async {
    final base = await _connexion.base();
    try {
      return await action(base);
    } catch (_) {
      if (!_connexion.estPerimee(base)) rethrow;
      if (relancer) return _executer(action);
      throw _perdue;
    }
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
          String statement, List<Object?> args) =>
      _executer((e) => e.runSelect(statement, args), relancer: true);

  @override
  Future<int> runInsert(String statement, List<Object?> args) =>
      _executer((e) => e.runInsert(statement, args));

  @override
  Future<int> runUpdate(String statement, List<Object?> args) =>
      _executer((e) => e.runUpdate(statement, args));

  @override
  Future<int> runDelete(String statement, List<Object?> args) =>
      _executer((e) => e.runDelete(statement, args));

  @override
  Future<void> runCustom(String statement, [List<Object?>? args]) =>
      _executer((e) => e.runCustom(statement, args));

  @override
  Future<void> runBatched(BatchedStatements statements) =>
      _executer((e) => e.runBatched(statements));

  @override
  TransactionExecutor beginTransaction() => _TransactionPoste(_connexion);

  @override
  QueryExecutor beginExclusive() =>
      throw UnsupportedError('Accès exclusif impossible depuis un poste');

  @override
  Future<void> close() async {}
}

class _TransactionPoste extends TransactionExecutor {
  _TransactionPoste(this._connexion);
  final ConnexionPoste _connexion;

  DatabaseConnection? _base;
  TransactionExecutor? _interne;
  bool _aEcrit = false;

  @override
  SqlDialect get dialect => SqlDialect.sqlite;

  @override
  bool get supportsNestedTransactions => false;

  @override
  Future<bool> ensureOpen(QueryExecutorUser user) async {
    if (_interne != null) return true;
    final base = _base = await _connexion.base();
    final interne = base.beginTransaction();
    final resultat = await _executer(() => interne.ensureOpen(user));
    _interne = interne;
    return resultat;
  }

  Future<T> _executer<T>(Future<T> Function() action) async {
    try {
      return await action();
    } catch (_) {
      if (_connexion.estPerimee(_base!)) throw ExecuteurPoste._perdue;
      rethrow;
    }
  }

  Future<T> _ecrire<T>(Future<T> Function() action) {
    _aEcrit = true;
    return _executer(action);
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
          String statement, List<Object?> args) =>
      _executer(() => _interne!.runSelect(statement, args));

  @override
  Future<int> runInsert(String statement, List<Object?> args) =>
      _ecrire(() => _interne!.runInsert(statement, args));

  @override
  Future<int> runUpdate(String statement, List<Object?> args) =>
      _ecrire(() => _interne!.runUpdate(statement, args));

  @override
  Future<int> runDelete(String statement, List<Object?> args) =>
      _ecrire(() => _interne!.runDelete(statement, args));

  @override
  Future<void> runCustom(String statement, [List<Object?>? args]) =>
      _ecrire(() => _interne!.runCustom(statement, args));

  @override
  Future<void> runBatched(BatchedStatements statements) =>
      _ecrire(() => _interne!.runBatched(statements));

  @override
  Future<void> send() async {
    final interne = _interne;
    if (interne == null) return;
    if (!_aEcrit) return _executer(interne.send);

    final id = const Uuid().v4();
    await _executer(
        () => interne.runCustom(GardePosteVendeur.marqueurTransaction, [id]));
    try {
      await interne.send();
    } catch (_) {
      if (!_connexion.estPerimee(_base!)) rethrow;
      // Coupure au moment exact de la validation : la vente est peut-être
      // déjà enregistrée. On le demande au PC admin au lieu de laisser le
      // vendeur la saisir deux fois.
      final bool validee;
      try {
        validee = await _connexion.transactionValidee(id);
      } catch (_) {
        throw const ConnexionPosteException(
            'Connexion perdue pendant l\'enregistrement. AVANT de '
            'recommencer, vérifiez dans la liste si l\'opération a été '
            'enregistrée.');
      }
      if (!validee) throw ExecuteurPoste._perdue;
    }
  }

  @override
  Future<void> rollback() async {
    final interne = _interne;
    // Liaison coupée : le PC admin a déjà annulé de son côté.
    if (interne == null || _connexion.estPerimee(_base!)) return;
    try {
      await interne.rollback();
    } catch (_) {
      if (!_connexion.estPerimee(_base!)) rethrow;
    }
  }

  @override
  TransactionExecutor beginTransaction() =>
      throw UnsupportedError('Transactions imbriquées non prises en charge');

  @override
  QueryExecutor beginExclusive() =>
      throw UnsupportedError('Accès exclusif impossible depuis un poste');

  @override
  Future<void> close() async {}
}

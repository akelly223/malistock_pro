import 'package:drift/drift.dart';

import '../../core/constants/db_constants.dart';
import '../../core/permissions/permissions.dart';
import '../../domain/entities/caisse.dart';
import '../local/database.dart';

/// Caisse par vendeur.
///
/// Obligatoire sur un poste vendeur, facultative ailleurs : sur un PC
/// unique, tant que personne n'ouvre de caisse, rien n'est enregistré ici
/// et les ventes fonctionnent exactement comme avant.
class CaisseRepository {
  final AppDatabase db;
  CaisseRepository(this.db);

  // ── Consultation ────────────────────────────────────────────────

  Future<CaisseSession?> _ouverte(int userId) =>
      (db.select(db.caisseSessions)
            ..where((s) => s.userId.equals(userId) & s.dateCloture.isNull()))
          .getSingleOrNull();

  Future<CaisseSessionEntity?> getCaisseOuverte(int userId) async {
    final session = await _ouverte(userId);
    return session == null ? null : (await _avecMouvements([session])).single;
  }

  /// Caisses ouvertes pendant [jour], plus récentes d'abord.
  Future<List<CaisseSessionEntity>> getCaissesDuJour(DateTime jour) async {
    final debut = DateTime(jour.year, jour.month, jour.day);
    final fin = DateTime(jour.year, jour.month, jour.day + 1);
    return _avecMouvements(await (db.select(db.caisseSessions)
          ..where((s) =>
              s.dateOuverture.isBiggerOrEqualValue(debut) &
              s.dateOuverture.isSmallerThanValue(fin))
          ..orderBy([(s) => OrderingTerm.desc(s.dateOuverture)]))
        .get());
  }

  /// Caisses d'un autre jour que personne n'a clôturées.
  Future<List<CaisseSessionEntity>> getCaissesOubliees() async {
    final now = DateTime.now();
    return _avecMouvements(await (db.select(db.caisseSessions)
          ..where((s) =>
              s.dateCloture.isNull() &
              s.dateOuverture.isSmallerThanValue(
                  DateTime(now.year, now.month, now.day)))
          ..orderBy([(s) => OrderingTerm.asc(s.dateOuverture)]))
        .get());
  }

  Future<List<CaisseSessionEntity>> _avecMouvements(
      List<CaisseSession> sessions) async {
    if (sessions.isEmpty) return const [];
    final lignes = await (db.select(db.caisseMouvements)
          ..where((m) => m.sessionId.isIn(sessions.map((s) => s.id)))
          ..orderBy([(m) => OrderingTerm.desc(m.id)]))
        .get();
    return [
      for (final s in sessions)
        CaisseSessionEntity(
          id: s.id,
          userId: s.userId,
          userNom: s.userNom,
          fondInitial: s.fondInitial,
          dateOuverture: s.dateOuverture,
          dateCloture: s.dateCloture,
          especesAttendues: s.especesAttendues,
          especesComptees: s.especesComptees,
          note: s.note,
          mouvements: [
            for (final m in lignes)
              if (m.sessionId == s.id)
                CaisseMouvementEntity(
                  date: m.dateMouvement,
                  type: TypeMouvementCaisse.fromCode(m.type),
                  documentNumero: m.documentNumero,
                  modePaiement: m.modePaiement,
                  montant: m.montant,
                  libelle: m.libelle,
                ),
          ],
        ),
    ];
  }

  // ── Ouverture / clôture ─────────────────────────────────────────

  Future<void> ouvrir({
    required int userId,
    required String userNom,
    required double fondInitial,
  }) =>
      db.transaction(() async {
        if (await _ouverte(userId) != null) {
          throw Exception('Votre caisse est déjà ouverte.');
        }
        await db.into(db.caisseSessions).insert(CaisseSessionsCompanion.insert(
              userId: userId,
              userNom: userNom,
              fondInitial: Value(fondInitial),
              dateOuverture: DateTime.now(),
            ));
      });

  /// Clôture la caisse ouverte de [userId] et la retourne, avec son écart.
  Future<CaisseSessionEntity> cloturer({
    required int userId,
    required double especesComptees,
    String? note,
  }) =>
      db.transaction(() async {
        final session = await _ouverte(userId);
        if (session == null) throw Exception('Cette caisse est déjà clôturée.');
        final avant = (await _avecMouvements([session])).single;
        // Forme exacte vérifiée par GardePosteVendeur : un poste ne peut
        // clôturer que la caisse ouverte de son propre vendeur.
        await db.customUpdate(
          'UPDATE caisse_sessions SET date_cloture = ?, especes_attendues = ?, '
          'especes_comptees = ?, note = ? '
          'WHERE id = ? AND date_cloture IS NULL AND user_id = ?',
          variables: [
            Variable.withDateTime(DateTime.now()),
            Variable.withReal(avant.especesAttendues),
            Variable.withReal(especesComptees),
            Variable<String>(note),
            Variable.withInt(session.id),
            Variable.withInt(userId),
          ],
          updates: {db.caisseSessions},
          updateKind: UpdateKind.update,
        );
        final apres = await (db.select(db.caisseSessions)
              ..where((s) => s.id.equals(session.id)))
            .getSingle();
        return (await _avecMouvements([apres])).single;
      });

  // ── Mouvements (à appeler DANS la transaction de l'opération) ────

  Future<void> _ajouter({
    required int sessionId,
    required TypeMouvementCaisse type,
    required double montant,
    required String mode,
    String? numero,
    String? libelle,
  }) =>
      db.into(db.caisseMouvements).insert(CaisseMouvementsCompanion.insert(
            sessionId: sessionId,
            dateMouvement: DateTime.now(),
            type: type.code,
            modePaiement: mode,
            montant: montant,
            documentNumero: Value(numero),
            libelle: Value(libelle),
          ));

  /// Argent reçu d'un client.
  Future<void> encaisser({
    required int userId,
    required double montant,
    required String? mode,
    required String numero,
    required TypeMouvementCaisse type,
  }) async {
    if (montant <= 0.01) return;
    final session = await _ouverte(userId);
    if (session == null) {
      if (Permissions.posteVendeur) throw const CaisseFermeeException();
      return;
    }
    await _ajouter(
      sessionId: session.id,
      type: type,
      montant: montant,
      mode: mode ?? DbConstants.paymentEspeces,
      numero: numero,
    );
  }

  /// Argent rendu à un client (trop-perçu, annulation). Il sort de la
  /// caisse encore ouverte qui avait encaissé cette vente, avec le même
  /// mode de paiement ; à défaut, en espèces de celle de [userId].
  Future<void> rembourser({
    required int userId,
    required double montant,
    required String numero,
    required TypeMouvementCaisse type,
  }) async {
    var reste = montant;
    if (reste <= 0.01) return;
    final encaisse = await db.customSelect(
      '''
      SELECT m.session_id AS session_id, m.mode_paiement AS mode,
             SUM(m.montant) AS net
      FROM caisse_mouvements m
      JOIN caisse_sessions s ON s.id = m.session_id
      WHERE m.document_numero = ? AND s.date_cloture IS NULL
      GROUP BY m.session_id, m.mode_paiement
      HAVING SUM(m.montant) > 0.01
      ORDER BY s.user_id = ? DESC, m.mode_paiement = 'especes' DESC
      ''',
      variables: [Variable.withString(numero), Variable.withInt(userId)],
    ).get();
    for (final ligne in encaisse) {
      if (reste <= 0.01) return;
      final net = (ligne.data['net'] as num).toDouble();
      final rendu = reste < net ? reste : net;
      await _ajouter(
        sessionId: ligne.data['session_id'] as int,
        type: type,
        montant: -rendu,
        mode: ligne.data['mode'] as String,
        numero: numero,
      );
      reste -= rendu;
    }
    if (reste <= 0.01) return;
    final session = await _ouverte(userId);
    if (session == null) {
      if (Permissions.posteVendeur) throw const CaisseFermeeException();
      return;
    }
    await _ajouter(
      sessionId: session.id,
      type: type,
      montant: -reste,
      mode: DbConstants.paymentEspeces,
      numero: numero,
    );
  }

  /// Entrée ou sortie d'espèces sans vente (monnaie ajoutée, petit achat,
  /// argent remis au patron).
  Future<void> mouvementManuel({
    required int userId,
    required bool sortie,
    required double montant,
    required String libelle,
  }) =>
      db.transaction(() async {
        final session = await _ouverte(userId);
        if (session == null) throw const CaisseFermeeException();
        await _ajouter(
          sessionId: session.id,
          type:
              sortie ? TypeMouvementCaisse.sortie : TypeMouvementCaisse.entree,
          montant: sortie ? -montant : montant,
          mode: DbConstants.paymentEspeces,
          libelle: libelle,
        );
      });
}

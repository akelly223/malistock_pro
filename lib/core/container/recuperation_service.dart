import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;

import '../constants/db_constants.dart';
import 'temp_workspace_service.dart';

/// Opérations d'une session interrompue (coupure de courant, plantage)
/// qui n'avaient pas encore été réécrites dans le fichier `.mstk`.
class SessionInterrompue {
  /// Dossier de travail laissé par la session interrompue.
  final Directory dossier;

  /// Fichier `.mstk` auquel appartiennent ces données.
  final String cheminMstk;

  /// Date de la dernière opération connue.
  final DateTime date;

  const SessionInterrompue(this.dossier, this.cheminMstk, this.date);
}

/// Repère les dossiers de travail contenant des opérations absentes du
/// `.mstk`, pour proposer de les récupérer au lieu de les supprimer.
///
/// Principe : un témoin (`<dossier>.modifie`, À CÔTÉ du dossier pour ne
/// jamais entrer dans le `.mstk`) est posé à la première écriture
/// suivant une sauvegarde, et retiré une fois la sauvegarde réussie. Un
/// témoin encore présent au démarrage signifie donc exactement « des
/// opérations n'ont pas été enregistrées ».
abstract final class RecuperationService {
  static const suffixeTemoin = '.modifie';

  static File _temoin(Directory dossier) =>
      File('${dossier.path}$suffixeTemoin');

  static void marquerModifie(Directory dossier, String cheminMstk) {
    _temoin(dossier).writeAsStringSync(
      jsonEncode({
        'mstk': File(cheminMstk).absolute.path,
        'date': DateTime.now().millisecondsSinceEpoch,
      }),
      flush: true,
    );
  }

  static void marquerEnregistre(Directory dossier) {
    final temoin = _temoin(dossier);
    if (temoin.existsSync()) temoin.deleteSync();
  }

  static bool estModifie(Directory dossier) => _temoin(dossier).existsSync();

  /// Sessions récupérables, les plus récentes en premier. [dossierActif]
  /// (session en cours) est toujours exclu.
  static Future<List<SessionInterrompue>> lister(
      {String? dossierActif}) async {
    final sessions = <SessionInterrompue>[];
    for (final dossier in await TempWorkspaceService.listerDossiers()) {
      if (dossierActif != null && p.equals(dossier.path, dossierActif)) {
        continue;
      }
      final session = _lire(dossier);
      if (session != null) sessions.add(session);
    }
    sessions.sort((a, b) => b.date.compareTo(a.date));
    return sessions;
  }

  static SessionInterrompue? _lire(Directory dossier) {
    try {
      final base = File(p.join(dossier.path, DbConstants.dbFileName));
      if (!base.existsSync()) return null;
      final json = jsonDecode(_temoin(dossier).readAsStringSync()) as Map;
      // Le témoin n'est posé qu'à la PREMIÈRE écriture : la date de la
      // base est plus proche de la dernière opération.
      final temoin =
          DateTime.fromMillisecondsSinceEpoch(json['date'] as int);
      final fichier = base.lastModifiedSync();
      return SessionInterrompue(dossier, json['mstk'] as String,
          fichier.isAfter(temoin) ? fichier : temoin);
    } catch (_) {
      return null;
    }
  }

  static Future<List<SessionInterrompue>> pourFichier(String cheminMstk,
      {String? dossierActif}) async {
    final cible = File(cheminMstk).absolute.path;
    return (await lister(dossierActif: dossierActif))
        .where((s) => p.equals(s.cheminMstk, cible))
        .toList();
  }

  static Future<void> abandonner(SessionInterrompue session) async {
    marquerEnregistre(session.dossier);
    await TempWorkspaceService.supprimerDossier(session.dossier);
  }
}

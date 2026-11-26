import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;

import '../constants/db_constants.dart';
import '../container/mstk_container_service.dart';
import '../container/mstk_exceptions.dart';
import '../container/mstk_header.dart';
import '../container/temp_workspace_service.dart';
import '../utils/folder_copy_utils.dart';

/// Résultat d'une opération de sauvegarde, pour remonter un message
/// clair à l'utilisateur sans exposer de détails techniques bruts.
class BackupResult {
  final bool succes;
  final String message;
  final String? filePath;

  /// Vrai quand la sauvegarde a été refusée parce que le fichier
  /// `.mstk` ouvert n'a pas de mot de passe (voir [BackupService]).
  final bool motDePasseManquant;

  const BackupResult({
    required this.succes,
    required this.message,
    this.filePath,
    this.motDePasseManquant = false,
  });
}

/// Le fichier choisi pour une restauration ne contient pas de données
/// MaliStock Pro (aucune base trouvée après déchiffrement/extraction).
final class SauvegardeInvalideException extends MstkException {
  const SauvegardeInvalideException(
      [super.message =
          'Ce fichier n\'est pas une sauvegarde MaliStock Pro valide.']);
}

/// Sauvegarde et restauration des données d'un fichier `.mstk` ouvert.
///
/// Une sauvegarde est un fichier `.mstkbak` au format binaire EXACT
/// d'un `.mstk` (en-tête + AES-256-GCM, clé dérivée par PBKDF2-HMAC-
/// SHA256 210 000 itérations) : jamais de base SQLite lisible en clair.
///
/// Mot de passe OBLIGATOIRE : la clé embarquée (fichier sans mot de
/// passe) n'est pas une vraie protection — une sauvegarde sur clé USB
/// perdue doit rester illisible. Sans mot de passe sur le fichier
/// ouvert, toute sauvegarde est refusée ([BackupResult.motDePasseManquant]).
///
/// Les sauvegardes sont rangées À CÔTÉ du `.mstk`, dans
/// [nomDossierSauvegardes] — jamais dans le dossier de travail (sinon
/// elles seraient réembarquées dans le `.mstk` à chaque enregistrement).
abstract final class BackupService {
  static const String extension = 'mstkbak';
  static const String nomDossierSauvegardes = 'Sauvegardes MaliStock';
  static const int longueurMinimaleMotDePasse = 8;

  /// Ancien emplacement (dans le dossier de travail) des sauvegardes
  /// `.zip` EN CLAIR des versions précédentes — voir
  /// [migrerAnciennesSauvegardes].
  static const String ancienDossierSauvegardes = 'sauvegardes';

  static Directory dossierParDefaut(String cheminMstk) =>
      Directory(p.join(p.dirname(cheminMstk), nomDossierSauvegardes));

  static String _prefixe(String cheminMstk) =>
      '${p.basenameWithoutExtension(cheminMstk)}_sauvegarde_';

  static String nomFichierSauvegarde(String cheminMstk, DateTime date) =>
      '${_prefixe(cheminMstk)}${formatHorodatage(date)}.$extension';

  static bool _aUnMotDePasse(String? motDePasse) =>
      motDePasse != null && motDePasse.isNotEmpty;

  static const _resultatMotDePasseManquant = BackupResult(
    succes: false,
    motDePasseManquant: true,
    message: 'Votre fichier n\'a pas de mot de passe : définissez-en un '
        '(Paramètres > Sauvegarde) pour pouvoir créer des sauvegardes '
        'chiffrées.',
  );

  /// Crée une sauvegarde chiffrée de [dossierTravail] à
  /// [cheminDestination], ou par défaut dans [dossierParDefaut].
  ///
  /// L'appelant doit avoir fait `PRAGMA wal_checkpoint(FULL)` avant.
  static Future<BackupResult> exporterSauvegarde({
    required Directory dossierTravail,
    required String cheminMstk,
    required String? motDePasse,
    String? cheminDestination,
  }) async {
    if (!_aUnMotDePasse(motDePasse)) return _resultatMotDePasseManquant;
    try {
      await migrerAnciennesSauvegardes(
        dossierTravail: dossierTravail,
        cheminMstk: cheminMstk,
        motDePasse: motDePasse!,
      );

      final destination = cheminDestination ??
          p.join(dossierParDefaut(cheminMstk).path,
              nomFichierSauvegarde(cheminMstk, DateTime.now()));
      await MstkContainerService.exporterDossierChiffre(
        dossierSource: dossierTravail,
        cheminDestination: destination,
        motDePasse: motDePasse,
        exclureALaRacine: {ancienDossierSauvegardes},
      );
      return BackupResult(
        succes: true,
        message: 'Sauvegarde chiffrée créée avec succès.',
        filePath: destination,
      );
    } catch (e) {
      return BackupResult(
        succes: false,
        message: 'Erreur lors de la sauvegarde : $e',
      );
    }
  }

  /// Sauvegardes `.mstkbak` de ce fichier `.mstk` dans
  /// [dossierParDefaut], les plus récentes en premier.
  static Future<List<File>> listerSauvegardes(String cheminMstk) async {
    final dossier = dossierParDefaut(cheminMstk);
    if (!await dossier.exists()) return [];
    final prefixe = _prefixe(cheminMstk).toLowerCase();
    final fichiers = dossier
        .listSync()
        .whereType<File>()
        .where((f) {
          final nom = p.basename(f.path).toLowerCase();
          return nom.startsWith(prefixe) && nom.endsWith('.$extension');
        })
        .toList();
    fichiers.sort(
        (a, b) => b.statSync().modified.compareTo(a.statSync().modified));
    return fichiers;
  }

  /// Sauvegarde automatique quotidienne : ne fait rien (`null`) si une
  /// sauvegarde existe déjà aujourd'hui.
  static Future<BackupResult?> sauvegarderAutomatiquementSiNecessaire({
    required Directory dossierTravail,
    required String cheminMstk,
    required String? motDePasse,
  }) async {
    if (!_aUnMotDePasse(motDePasse)) return _resultatMotDePasseManquant;
    try {
      final existantes = await listerSauvegardes(cheminMstk);
      final aujourdHui = DateTime.now();
      final dejaFaite = existantes.any((f) {
        final m = f.statSync().modified;
        return m.year == aujourdHui.year &&
            m.month == aujourdHui.month &&
            m.day == aujourdHui.day;
      });
      if (dejaFaite) return null;
      return await exporterSauvegarde(
        dossierTravail: dossierTravail,
        cheminMstk: cheminMstk,
        motDePasse: motDePasse,
      );
    } catch (e) {
      return BackupResult(
        succes: false,
        message: 'Sauvegarde automatique impossible : $e',
      );
    }
  }

  /// Convertit les anciennes sauvegardes `.zip` EN CLAIR rangées dans
  /// le dossier de travail (versions précédentes) en `.mstkbak`
  /// chiffrés dans [dossierParDefaut], puis supprime l'ancien dossier.
  /// Retourne le nombre de sauvegardes converties.
  ///
  /// Après une conversion (> 0), l'appelant doit réenregistrer le
  /// `.mstk` pour qu'il ne contienne plus ces anciennes archives.
  static Future<int> migrerAnciennesSauvegardes({
    required Directory dossierTravail,
    required String cheminMstk,
    required String motDePasse,
  }) async {
    final ancien =
        Directory(p.join(dossierTravail.path, ancienDossierSauvegardes));
    if (!await ancien.exists()) return 0;

    var convertis = 0;
    final zips = ancien
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.zip'));
    for (final zip in zips) {
      final date = zip.statSync().modified;
      final destination = p.join(dossierParDefaut(cheminMstk).path,
          nomFichierSauvegarde(cheminMstk, date));
      if (!File(destination).existsSync()) {
        await MstkContainerService.chiffrerZipVersFichier(
          zipBytes: await zip.readAsBytes(),
          cheminDestination: destination,
          motDePasse: motDePasse,
        );
        await File(destination).setLastModified(date);
      }
      convertis++;
    }
    await TempWorkspaceService.supprimerDossier(ancien);
    return convertis;
  }

  /// Indique si [cheminSauvegarde] exige un mot de passe pour être lu
  /// (toujours faux pour une ancienne sauvegarde `.zip` en clair).
  static Future<bool> exigeMotDePasse(String cheminSauvegarde) async {
    if (cheminSauvegarde.toLowerCase().endsWith('.zip')) return false;
    final raf = await File(cheminSauvegarde).open();
    try {
      final entete =
          Uint8List.fromList(await raf.read(MstkHeader.headerLength));
      return MstkHeader.decode(entete).motDePasseRequis;
    } finally {
      await raf.close();
    }
  }

  /// Déchiffre (ou extrait, pour une ancienne `.zip`) [cheminSauvegarde]
  /// dans un nouveau dossier temporaire et vérifie qu'il contient bien
  /// une base MaliStock Pro. L'appelant doit supprimer le dossier
  /// retourné (`TempWorkspaceService.supprimerDossier`) une fois utilisé.
  ///
  /// Lève [MstkAuthentificationException] si le mot de passe est faux,
  /// [SauvegardeInvalideException] si le contenu n'est pas reconnu.
  static Future<Directory> preparerRestauration(
    String cheminSauvegarde, {
    String? motDePasse,
  }) async {
    final dossier = await TempWorkspaceService.creerDossier();
    try {
      final octets = await File(cheminSauvegarde).readAsBytes();
      if (cheminSauvegarde.toLowerCase().endsWith('.zip')) {
        MstkContainerService.extraireZipEnClair(octets, dossier);
      } else {
        await MstkContainerService.dechiffrerVersDossier(
          octetsFichier: octets,
          cible: dossier,
          motDePasse: motDePasse,
        );
      }
      // Une ancienne sauvegarde peut elle-même contenir d'anciennes
      // sauvegardes en clair : jamais réintroduites.
      final imbriquees =
          Directory(p.join(dossier.path, ancienDossierSauvegardes));
      if (await imbriquees.exists()) await imbriquees.delete(recursive: true);

      if (!File(p.join(dossier.path, DbConstants.dbFileName)).existsSync()) {
        throw const SauvegardeInvalideException();
      }
      return dossier;
    } catch (_) {
      await TempWorkspaceService.supprimerDossier(dossier);
      rethrow;
    }
  }

  /// Remplace tout le contenu de [cible] (dossier de travail, connexion
  /// SQLite FERMÉE) par les données reconnues de [source].
  static Future<void> remplacerContenu({
    required Directory source,
    required Directory cible,
  }) async {
    for (final entite in cible.listSync(recursive: false)) {
      if (entite is Directory) {
        await TempWorkspaceService.supprimerDossier(entite);
      } else {
        await _supprimerFichierAvecRetry(File(entite.path));
      }
    }
    final ignores = await copierDossierDonneesApp(source, cible);
    if (ignores.isNotEmpty) {
      throw FileSystemException(
          'Copie incomplète de la sauvegarde', ignores.first);
    }
  }

  static Future<void> _supprimerFichierAvecRetry(File fichier) async {
    for (var tentative = 0; tentative < 5; tentative++) {
      try {
        await fichier.delete();
        return;
      } catch (_) {
        await Future.delayed(Duration(milliseconds: 300 * (tentative + 1)));
      }
    }
    await fichier.delete();
  }

  static String formatHorodatage(DateTime date) {
    String d2(int v) => v.toString().padLeft(2, '0');
    return '${date.year.toString().padLeft(4, '0')}-${d2(date.month)}-'
        '${d2(date.day)}_${d2(date.hour)}${d2(date.minute)}${d2(date.second)}';
  }
}

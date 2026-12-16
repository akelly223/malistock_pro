import 'dart:async';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/container/active_container_context.dart';
import '../../core/container/mstk_container_service.dart';
import '../../core/container/recuperation_service.dart';
import '../../core/services/backup_service.dart';
import 'repository_providers.dart';
import 'serveur_postes_provider.dart';
import 'session_provider.dart';

/// État du conteneur `.mstk` actuellement ouvert : `null` tant
/// qu'aucun dossier n'est ouvert (l'écran d'accueil doit s'afficher).
final activeContainerProvider =
    StateNotifierProvider<ActiveContainerNotifier, OpenedMstkContainer?>(
        (ref) => ActiveContainerNotifier(ref));

/// Délai d'inactivité après la dernière écriture avant de déclencher
/// l'auto-sauvegarde (voir [ActiveContainerNotifier._demarrerAutosave]).
/// Assez court pour qu'une fermeture (bouton X) tombe presque toujours
/// après une sauvegarde déjà à jour, assez long pour ne pas rechiffrer
/// le conteneur entier à chaque ligne d'un import de plusieurs
/// centaines d'articles.
const _delaiAutosave = Duration(seconds: 2);

/// Attente maximale avant une auto-sauvegarde, même si les écritures ne
/// s'arrêtent jamais : avec plusieurs postes vendeurs, l'accalmie de
/// [_delaiAutosave] pourrait ne pas arriver de la journée.
const _delaiMaxAutosave = Duration(seconds: 10);

class ActiveContainerNotifier extends StateNotifier<OpenedMstkContainer?> {
  final Ref _ref;
  ActiveContainerNotifier(this._ref) : super(null);

  StreamSubscription<void>? _ecouteModifications;
  Timer? _minuteurAutosave;
  bool _sauvegardeEnCours = false;
  bool _autreSauvegardeDemandee = false;

  /// Date de la première écriture non encore enregistrée dans le `.mstk`.
  DateTime? _premiereModification;

  /// Ferme le conteneur actuellement ouvert, s'il y en a un : ferme
  /// explicitement la connexion `AppDatabase` AVANT toute manipulation
  /// de fichiers (verrous Windows — même raisonnement que
  /// `BackupService`), puis invalide le provider pour qu'une nouvelle
  /// instance soit reconstruite au prochain accès.
  ///
  /// Réinitialise aussi la session utilisateur : l'utilisateur connecté
  /// appartient à la base du fichier qu'on ferme, il n'a aucun sens
  /// dans un autre fichier (ou aucun fichier) une fois celui-ci fermé.
  Future<void> fermer() async {
    final container = state;
    if (container == null) return;

    // Les postes vendeurs d'abord : plus aucune écriture ne doit arriver
    // après l'enregistrement qui suit.
    await _ref.read(serveurPostesProvider.notifier).surFermetureDossier();

    // Enregistre les toutes dernières opérations (celles que l'auto-
    // sauvegarde n'a pas encore eu le temps d'écrire). En cas d'échec, le
    // dossier de travail est conservé pour rester récupérable.
    var conserverDossier = false;
    await _attendreFinSauvegarde();
    if (_premiereModification != null) {
      try {
        await sauvegarder();
      } catch (_) {
        conserverDossier = true;
      }
    }
    _arreterAutosave();
    await _ref.read(databaseProvider).close();
    // ActiveContainerContext ET state DOIVENT être vidés AVANT
    // d'invalider databaseProvider : si un écran l'observe encore à cet
    // instant, l'invalidation le reconstruit immédiatement (pas
    // paresseusement), et il ne doit jamais pouvoir repointer sur le
    // dossier de travail de [container] pendant que la ligne suivante
    // s'apprête à le supprimer.
    ActiveContainerContext.definir(null);
    state = null;
    _ref.invalidate(databaseProvider);

    await MstkContainerService.fermer(container,
        conserverDossier: conserverDossier);
    _ref.read(sessionProvider.notifier).logout();
  }

  Future<void> ouvrir(File fichier, {String? motDePasse}) async {
    await fermer();
    final container =
        await MstkContainerService.ouvrir(fichier, motDePasse: motDePasse);
    _activer(container);
  }

  Future<void> creerNouveau(File fichier, {String? motDePasse}) async {
    await fermer();
    final container = await MstkContainerService.creerNouveau(fichier,
        motDePasse: motDePasse);
    _activer(container);
  }

  void _activer(OpenedMstkContainer container) {
    ActiveContainerContext.definir(container.dossierTravail.path);
    state = container;
    // Au cas où databaseProvider aurait déjà été lu avant l'ouverture
    // (ne devrait pas arriver avec la garde du routeur, mais sans
    // risque de le faire par sécurité).
    _ref.invalidate(databaseProvider);
    _demarrerAutosave();
    unawaited(_ref.read(serveurPostesProvider.notifier).surDossierOuvert());
  }

  /// Écoute chaque écriture validée sur `AppDatabase` (`tableUpdates()`,
  /// mécanisme natif de Drift utilisé aussi par les requêtes `.watch()`)
  /// et programme une auto-sauvegarde après [_delaiAutosave] d'accalmie.
  /// Redémarré depuis zéro à chaque nouvelle écriture : un import de
  /// nombreux articles ne déclenche qu'UNE sauvegarde, juste après la
  /// dernière ligne, jamais une par ligne — dans la limite de
  /// [_delaiMaxAutosave].
  void _demarrerAutosave() {
    _ecouteModifications?.cancel();
    _ecouteModifications =
        _ref.read(databaseProvider).tableUpdates().listen((_) {
      _noterModification();
      _programmerAutosave();
    });
  }

  void _noterModification() {
    final container = state;
    if (container == null || _premiereModification != null) return;
    _premiereModification = DateTime.now();
    try {
      RecuperationService.marquerModifie(
          container.dossierTravail, container.cheminFichier);
    } catch (_) {
      // Le témoin n'est qu'un filet de sécurité : son échec ne doit pas
      // gêner la vente en cours.
    }
  }

  void _programmerAutosave() {
    final debut = _premiereModification ?? DateTime.now();
    final reste = _delaiMaxAutosave - DateTime.now().difference(debut);
    final delai = reste < _delaiAutosave ? reste : _delaiAutosave;
    _minuteurAutosave?.cancel();
    _minuteurAutosave =
        Timer(delai.isNegative ? Duration.zero : delai, _declencherAutosave);
  }

  void _arreterAutosave() {
    _ecouteModifications?.cancel();
    _ecouteModifications = null;
    _minuteurAutosave?.cancel();
    _minuteurAutosave = null;
    _autreSauvegardeDemandee = false;
    _premiereModification = null;
  }

  Future<void> _attendreFinSauvegarde() async {
    while (_sauvegardeEnCours) {
      await Future.delayed(const Duration(milliseconds: 50));
    }
  }

  Future<void> _declencherAutosave() async {
    if (_sauvegardeEnCours) {
      // Une sauvegarde (auto ou manuelle) est déjà en cours : on
      // redemandera une auto-sauvegarde juste après, plutôt que de
      // lancer deux réécritures concurrentes du même fichier.
      _autreSauvegardeDemandee = true;
      return;
    }
    _sauvegardeEnCours = true;
    try {
      await _enregistrer();
    } catch (_) {
      // Best-effort et silencieux : une auto-sauvegarde en tâche de
      // fond ne doit jamais interrompre l'utilisateur. La sauvegarde
      // manuelle (menu Fichier) et la fermeture de fenêtre
      // (`CloseSaveGuard`) resignalent l'erreur explicitement si elle
      // persiste.
    } finally {
      _sauvegardeEnCours = false;
      if (_autreSauvegardeDemandee) {
        _autreSauvegardeDemandee = false;
        _minuteurAutosave = Timer(_delaiAutosave, _declencherAutosave);
      }
    }
  }

  /// Enregistre le conteneur ouvert sur disque (rechiffrement),
  /// après avoir vidé le WAL SQLite pour que le fichier sur disque
  /// reflète bien toutes les écritures validées.
  Future<void> sauvegarder({String? nouveauMotDePasse}) =>
      _exclusif(() => _enregistrer(nouveauMotDePasse: nouveauMotDePasse));

  Future<void> _enregistrer({String? nouveauMotDePasse}) async {
    final container = state;
    if (container == null) return;
    // Remis à zéro AVANT l'instantané : une écriture survenant pendant la
    // sauvegarde n'y figure pas, elle doit donc en redemander une autre.
    final debutPrecedent = _premiereModification;
    _premiereModification = null;
    try {
      await _avecInstantane(
          container,
          () => MstkContainerService.sauvegarder(container,
              nouveauMotDePasse: nouveauMotDePasse));
      if (_premiereModification == null) {
        RecuperationService.marquerEnregistre(container.dossierTravail);
      }
    } catch (_) {
      _premiereModification = debutPrecedent ?? _premiereModification;
      rethrow;
    }
  }

  /// Exécute [action] avec une copie figée et cohérente de la base dans
  /// le dossier de travail (voir [MstkContainerService.nomInstantane]).
  Future<T> _avecInstantane<T>(
      OpenedMstkContainer container, Future<T> Function() action) async {
    final instantane = File(p.join(
        container.dossierTravail.path, MstkContainerService.nomInstantane));
    if (instantane.existsSync()) instantane.deleteSync();
    try {
      await _ref
          .read(databaseProvider)
          .customStatement('VACUUM INTO ?', [instantane.path]);
      return await action();
    } finally {
      if (instantane.existsSync()) instantane.deleteSync();
    }
  }

  /// Sauvegarde finale appelée par `CloseSaveGuard` juste avant de
  /// fermer réellement la fenêtre. Annule le minuteur d'auto-sauvegarde
  /// (devenu inutile) et attend qu'une auto-sauvegarde déjà en vol se
  /// termine avant d'en lancer une autre, pour ne jamais avoir deux
  /// réécritures concurrentes du même fichier `.mstk`.
  Future<void> sauvegarderPourFermeture() async {
    _minuteurAutosave?.cancel();
    _minuteurAutosave = null;
    await sauvegarder();
  }

  /// Exécute [action] sans jamais chevaucher une auto-sauvegarde du
  /// `.mstk` (attend celle en vol, bloque les suivantes le temps de
  /// l'action).
  Future<T> _exclusif<T>(Future<T> Function() action) async {
    while (_sauvegardeEnCours) {
      await Future.delayed(const Duration(milliseconds: 50));
    }
    _sauvegardeEnCours = true;
    try {
      return await action();
    } finally {
      _sauvegardeEnCours = false;
      if (_autreSauvegardeDemandee) {
        _autreSauvegardeDemandee = false;
        _minuteurAutosave = Timer(_delaiAutosave, _declencherAutosave);
      }
    }
  }

  /// Vrai si le fichier ouvert est protégé par un mot de passe (condition
  /// obligatoire pour créer une sauvegarde chiffrée).
  bool get aUnMotDePasse {
    final mdp = state?.motDePasse;
    return mdp != null && mdp.isNotEmpty;
  }

  /// Définit (ou change) le mot de passe du fichier ouvert : le `.mstk`
  /// est immédiatement rechiffré avec ce nouveau mot de passe.
  Future<void> definirMotDePasse(String nouveauMotDePasse) =>
      sauvegarder(nouveauMotDePasse: nouveauMotDePasse);

  /// Crée une sauvegarde chiffrée `.mstkbak` (voir [BackupService]).
  /// Si d'anciennes sauvegardes en clair ont été converties au passage,
  /// le `.mstk` est réenregistré pour ne plus les contenir.
  Future<BackupResult> exporterSauvegarde({String? cheminDestination}) {
    return _exclusif(() async {
      final container = state;
      if (container == null) {
        return const BackupResult(
            succes: false, message: 'Aucun dossier ouvert.');
      }
      final avaitAnciennes = Directory(p.join(container.dossierTravail.path,
              BackupService.ancienDossierSauvegardes))
          .existsSync();
      final resultat = await _avecInstantane(
          container,
          () => BackupService.exporterSauvegarde(
                dossierTravail: container.dossierTravail,
                cheminMstk: container.cheminFichier,
                motDePasse: container.motDePasse,
                cheminDestination: cheminDestination,
              ));
      if (resultat.succes && avaitAnciennes) {
        await _enregistrer();
      }
      return resultat;
    });
  }

  /// Sauvegarde automatique quotidienne : `null` si rien à faire (déjà
  /// sauvegardé aujourd'hui), sinon le résultat — y compris un refus
  /// [BackupResult.motDePasseManquant] si le fichier n'a pas de mot de
  /// passe.
  Future<BackupResult?> sauvegardeAutomatiqueSiNecessaire() async {
    final container = state;
    if (container == null) return null;
    final existantes =
        await BackupService.listerSauvegardes(container.cheminFichier);
    final maintenant = DateTime.now();
    final dejaFaite = existantes.any((f) {
      final m = f.statSync().modified;
      return m.year == maintenant.year &&
          m.month == maintenant.month &&
          m.day == maintenant.day;
    });
    if (dejaFaite) return null;
    return exporterSauvegarde();
  }

  /// Remplace les données du fichier ouvert par [contenuRestaure]
  /// (dossier déjà déchiffré par `BackupService.preparerRestauration`),
  /// réenregistre le `.mstk` (chiffré avec SON mot de passe actuel),
  /// puis le rouvre : l'utilisateur doit se reconnecter.
  ///
  /// En cas d'échec pendant le remplacement, le `.mstk` sur disque n'est
  /// PAS modifié (il n'est réécrit qu'après une copie complète) : le
  /// fichier est simplement fermé et l'utilisateur revient à l'accueil.
  Future<void> restaurerDepuis(Directory contenuRestaure) async {
    final container = state;
    if (container == null) return;
    await _ref.read(serveurPostesProvider.notifier).surFermetureDossier();
    _arreterAutosave();
    while (_sauvegardeEnCours) {
      await Future.delayed(const Duration(milliseconds: 50));
    }
    final fichier = File(container.cheminFichier);
    final motDePasse = container.motDePasse;

    await _ref.read(databaseProvider).close();
    ActiveContainerContext.definir(null);
    state = null;
    _ref.invalidate(databaseProvider);

    try {
      await BackupService.remplacerContenu(
          source: contenuRestaure, cible: container.dossierTravail);
      await MstkContainerService.sauvegarder(container);
      RecuperationService.marquerEnregistre(container.dossierTravail);
    } finally {
      await MstkContainerService.fermer(container);
      _ref.read(sessionProvider.notifier).logout();
    }
    await ouvrir(fichier, motDePasse: motDePasse);
  }

  /// Sessions interrompues dont les opérations appartiennent au fichier
  /// actuellement ouvert.
  Future<List<SessionInterrompue>> sessionsInterrompues() async {
    final container = state;
    if (container == null) return const [];
    return RecuperationService.pourFichier(container.cheminFichier,
        dossierActif: container.dossierTravail.path);
  }

  /// Remet dans le fichier ouvert les opérations d'une session
  /// interrompue. Le `.mstk` actuel est d'abord copié à côté (chemin
  /// retourné), puis les données de [session] prennent sa place.
  Future<String> recupererSession(SessionInterrompue session) async {
    final chemin = state!.cheminFichier;
    final copie = '${p.withoutExtension(chemin)} - avant recuperation '
        '${BackupService.formatHorodatage(DateTime.now())}.mstk';
    await enregistrerCopie(File(copie));
    await restaurerDepuis(session.dossier);
    await RecuperationService.abandonner(session);
    return copie;
  }

  /// Enregistre une copie du conteneur ouvert à un autre emplacement,
  /// sans modifier le fichier ouvert ni son verrou.
  Future<void> enregistrerCopie(File nouveauFichier,
      {String? motDePasse}) async {
    final container = state;
    if (container == null) return;
    await _exclusif(() => _avecInstantane(
        container,
        () => MstkContainerService.enregistrerSousCopie(
            container, nouveauFichier,
            motDePasse: motDePasse)));
  }
}

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/permissions/permissions.dart';
import '../../core/reseau/config_reseau.dart';
import '../../core/reseau/connexion_poste.dart';
import '../../data/local/database.dart';
import 'session_provider.dart';

/// Réglage lu dans `main()` avant le premier affichage : `null` sur un PC
/// normal (PC admin ou PC unique).
final configPosteInitialeProvider =
    Provider<ConfigPosteVendeur?>((ref) => null);

/// Liaison avec le PC admin quand CE PC est un poste vendeur, sinon
/// `null`. C'est ce provider qui décide si l'application travaille sur un
/// `.mstk` local ou sur la base du PC admin.
final posteVendeurProvider =
    StateNotifierProvider<PosteVendeurNotifier, ConnexionPoste?>(
        (ref) => PosteVendeurNotifier(ref));

class PosteVendeurNotifier extends StateNotifier<ConnexionPoste?> {
  PosteVendeurNotifier(this._ref) : super(null) {
    final config = _ref.read(configPosteInitialeProvider);
    if (config != null) {
      final connexion = _creer(config);
      state = connexion;
      Permissions.posteVendeur = true;
      // Le PC admin n'est pas forcément déjà allumé : on affiche l'écran
      // de connexion tout de suite et on le cherche en arrière-plan.
      connexion.ouvrirEnArrierePlan();
    }
    // Déconnexion du vendeur, quel que soit l'écran qui la déclenche.
    _ref.listen(sessionProvider, (avant, apres) {
      if (avant != null && apres == null) {
        unawaited(state?.deconnecterVendeur());
      }
    });
  }

  final Ref _ref;

  ConnexionPoste _creer(ConfigPosteVendeur config) {
    final connexion = ConnexionPoste(
      adresse: config.adresse,
      port: config.port,
      code: config.code,
      idPoste: config.idPoste,
      schemaVersion: AppDatabase.versionSchema,
    );
    connexion.sessionTerminee.addListener(() {
      if (connexion.sessionTerminee.value != null && mounted) {
        _ref.read(sessionProvider.notifier).logout();
      }
    });
    // Le PC admin a changé d'adresse (box redémarrée) et a été retrouvé.
    connexion.adresseActuelle.addListener(() {
      unawaited(ConfigReseau.enregistrerPoste(ConfigPosteVendeur(
        adresse: connexion.adresseActuelle.value,
        port: config.port,
        code: config.code,
        idPoste: config.idPoste,
      )));
    });
    return connexion;
  }

  /// Transforme ce PC en poste vendeur. Lève `ConnexionPosteException`
  /// (message affichable) si le PC admin est introuvable ou refuse.
  Future<void> connecter({
    required String adresse,
    required int port,
    required String code,
  }) async {
    final config = ConfigPosteVendeur(
      adresse: adresse,
      port: port,
      code: code,
      idPoste: (await ConfigReseau.lirePoste())?.idPoste ??
          ConfigPosteVendeur.nouvelId(),
    );
    final connexion = _creer(config);
    try {
      await connexion.ouvrir();
    } catch (_) {
      await connexion.arreter();
      rethrow;
    }
    await ConfigReseau.enregistrerPoste(config);
    Permissions.posteVendeur = true;
    state = connexion;
  }

  /// Ce PC n'est plus un poste vendeur : retour à l'écran d'accueil.
  Future<void> quitter() async {
    final connexion = state;
    if (connexion == null) return;
    await ConfigReseau.oublierPoste();
    _ref.read(sessionProvider.notifier).logout();
    Permissions.posteVendeur = false;
    state = null;
    await connexion.arreter();
  }
}

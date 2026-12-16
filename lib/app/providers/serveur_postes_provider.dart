import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/reseau/config_reseau.dart';
import '../../core/reseau/maintien_eveil.dart';
import '../../core/reseau/protocole_poste.dart';
import '../../core/reseau/serveur_postes.dart';
import 'repository_providers.dart';

/// État du multi-postes sur le PC admin.
class EtatServeurPostes {
  final bool active;
  final bool enMarche;
  final String code;
  final String? erreur;
  final List<PosteConnecte> postes;

  const EtatServeurPostes({
    this.active = false,
    this.enMarche = false,
    this.code = '',
    this.erreur,
    this.postes = const [],
  });
}

final serveurPostesProvider =
    StateNotifierProvider<ServeurPostesNotifier, EtatServeurPostes>(
        (ref) => ServeurPostesNotifier(ref));

/// Démarre et arrête le serveur avec le `.mstk` ouvert (piloté par
/// `ActiveContainerNotifier`).
class ServeurPostesNotifier extends StateNotifier<EtatServeurPostes> {
  ServeurPostesNotifier(this._ref) : super(const EtatServeurPostes());

  final Ref _ref;
  ServeurPostes? _serveur;
  bool _dossierOuvert = false;

  /// Démarrages et arrêts s'exécutent l'un après l'autre : fermer un
  /// dossier juste après l'avoir ouvert ne doit pas laisser un serveur
  /// orphelin sur une base fermée.
  Future<void> _file = Future.value();

  Future<void> _enchainer(Future<void> Function() action) {
    final suite = _file.then((_) => action());
    _file = suite.catchError((_) {});
    return suite;
  }

  Future<void> surDossierOuvert() => _enchainer(() async {
        _dossierOuvert = true;
        final config = await ConfigReseau.lireServeur();
        if (config.actif) await _demarrer(config.code);
      });

  /// À attendre AVANT de fermer la base.
  Future<void> surFermetureDossier() => _enchainer(() async {
        _dossierOuvert = false;
        await _arreter();
        _publier(active: state.active);
      });

  /// Recharge le réglage pour l'afficher (écran Paramètres).
  Future<void> charger() => _enchainer(() async {
        final config = await ConfigReseau.lireServeur();
        _publier(active: config.actif, code: config.code, erreur: state.erreur);
      });

  Future<void> activer(bool actif) => _enchainer(() async {
        final config = await ConfigReseau.lireServeur();
        await ConfigReseau.enregistrerServeur(
            ConfigServeur(actif: actif, code: config.code));
        await _arreter();
        _publier(active: actif, code: config.code);
        if (actif && _dossierOuvert) await _demarrer(config.code);
      });

  /// Nouveau code : tous les postes devront le saisir à nouveau.
  Future<void> changerCode() => _enchainer(() async {
        final code = ProtocolePoste.genererCode();
        await ConfigReseau.enregistrerServeur(
            ConfigServeur(actif: state.active, code: code));
        await _arreter();
        _publier(active: state.active, code: code);
        if (state.active && _dossierOuvert) await _demarrer(code);
      });

  Future<void> deconnecter(String idPoste) async =>
      _serveur?.deconnecter(idPoste);

  Future<void> _demarrer(String code) async {
    try {
      _serveur = await ServeurPostes.demarrer(
        db: _ref.read(databaseProvider),
        code: code,
        surChangement: () => _publier(active: true, code: code),
        surEcriturePoste: (tables) {
          if (mounted) {
            _ref.read(ecrituresPostesProvider.notifier).noter(tables);
          }
        },
      );
      MaintienEveil.activer(true);
      _publier(active: true, code: code);
    } on SocketException {
      _publier(
        active: true,
        code: code,
        erreur: 'Le port ${ProtocolePoste.port} est déjà utilisé par un autre '
            'logiciel. Redémarrez ce PC, puis réessayez.',
      );
    } catch (e) {
      _publier(active: true, code: code, erreur: 'Démarrage impossible : $e');
    }
  }

  Future<void> _arreter() async {
    final serveur = _serveur;
    _serveur = null;
    if (serveur == null) return;
    MaintienEveil.activer(false);
    await serveur.arreter();
  }

  void _publier({required bool active, String? code, String? erreur}) {
    if (!mounted) return;
    state = EtatServeurPostes(
      active: active,
      enMarche: _serveur != null,
      code: code ?? state.code,
      erreur: erreur,
      postes: _serveur?.postes ?? const [],
    );
  }
}

/// Dernières tables modifiées par un poste vendeur. Enveloppées dans un
/// record pour que deux écritures identiques à la suite soient bien deux
/// événements distincts (voir `updateShouldNotify` du provider).
final ecrituresPostesProvider =
    StateNotifierProvider<EcrituresPostesNotifier, (Set<String>,)>(
        (ref) => EcrituresPostesNotifier());

class EcrituresPostesNotifier extends StateNotifier<(Set<String>,)> {
  EcrituresPostesNotifier() : super((const {},));

  void noter(Set<String> tables) => state = (tables,);

  @override
  bool updateShouldNotify((Set<String>,) old, (Set<String>,) current) => true;
}

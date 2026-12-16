import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/remote.dart';
import 'package:flutter/foundation.dart';
import 'package:stream_channel/stream_channel.dart';

import '../../domain/entities/user.dart';
import '../constants/app_identity.dart';
import 'canal_chiffre.dart';
import 'decouverte.dart';
import 'protocole_poste.dart';

enum EtatLiaison { connecte, reconnexion, arrete }

/// Liaison d'un poste vendeur avec le PC admin. Se reconnecte toute
/// seule après une coupure (et reconnecte le vendeur), sans que les
/// écrans en cours de saisie aient à être reconstruits.
class ConnexionPoste {
  ConnexionPoste({
    required this.adresse,
    required this.code,
    required this.idPoste,
    required this.schemaVersion,
    this.port = ProtocolePoste.port,
    String? nomPoste,
    this.versionApp = AppIdentity.version,
    this.decalageHorloge = Duration.zero,
    this.attenteMax = const Duration(seconds: 20),
  })  : nomPoste = nomPoste ?? Platform.localHostname,
        adresseActuelle = ValueNotifier(adresse);

  /// Adresse d'origine ; voir [adresseActuelle].
  final String adresse;

  /// Change quand le PC admin a reçu une autre adresse (box redémarrée)
  /// et a été retrouvé sur le réseau.
  final ValueNotifier<String> adresseActuelle;
  final int port;
  final String code;
  final String idPoste;
  final String nomPoste;
  final int schemaVersion;

  /// Remplacés seulement par les tests.
  final String versionApp;
  final Duration decalageHorloge;

  /// Temps laissé à une opération pour que la liaison revienne.
  final Duration attenteMax;

  final etat = ValueNotifier<EtatLiaison>(EtatLiaison.reconnexion);

  /// Le PC admin est en lecture seule (essai terminé).
  final lectureSeule = ValueNotifier<bool>(false);

  /// Raison du dernier échec de reconnexion.
  final probleme = ValueNotifier<String?>(null);

  /// Motif quand le PC admin a mis fin à la session du vendeur.
  final sessionTerminee = ValueNotifier<String?>(null);

  /// Tables modifiées, par n'importe quel poste ou par l'admin (ensemble
  /// vide = tout peut avoir changé, après une coupure).
  Stream<Set<String>> get modifications => _modifications.stream;
  final _modifications = StreamController<Set<String>>.broadcast();

  CanalChiffre? _canal;
  DatabaseConnection? _base;
  int _session = -1;
  StreamController<Object?>? _versDrift;

  /// Gardés en mémoire seulement, pour reprendre la session du vendeur
  /// après une coupure sans lui faire perdre sa saisie.
  (String, String)? _identifiants;
  int _numeroDemande = 0;
  final Map<int, Completer<Map<String, Object?>>> _demandes = {};
  Completer<void> _pret = Completer();
  bool _arrete = false;
  bool _reconnexionEnCours = false;

  static const _perdue =
      ConnexionPosteException('Connexion au PC admin perdue.');

  /// Première connexion : lève [ConnexionPosteException] si elle échoue.
  Future<void> ouvrir() async {
    await _ouvrirCanal();
    etat.value = EtatLiaison.connecte;
  }

  /// Démarre sans attendre : le PC admin est peut-être encore éteint.
  void ouvrirEnArrierePlan() => unawaited(_reconnecter());

  Future<void> _ouvrirCanal([String? autreAdresse]) async {
    final adresse = autreAdresse ?? adresseActuelle.value;
    final CanalChiffre canal;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..findProxy = (_) => 'DIRECT';
    try {
      final ws = await WebSocket.connect('ws://$adresse:$port/',
              compression: CompressionOptions.compressionOff,
              customClient: client)
          .timeout(const Duration(seconds: 8));
      ws.pingInterval = ProtocolePoste.ping;
      canal = await CanalChiffre.initier(ws, code)
          .timeout(const Duration(seconds: 8));
    } catch (_) {
      client.close(force: true);
      throw ConnexionPosteException(
          'PC admin introuvable à l\'adresse $adresse. Vérifiez qu\'il est '
          'allumé, que MaliStock Pro y est ouvert avec le multi-postes '
          'activé, et que les deux PC sont sur le même réseau.');
    }
    if (_arrete) {
      await canal.fermer();
      throw _perdue;
    }
    _canal = canal;
    canal.messages.listen(_recevoir);
    unawaited(canal.ferme.then((_) => _surCoupure(canal)));

    final Map<String, Object?> reponse;
    try {
      reponse = await _demander({
        'type': 'bonjour',
        'protocole': ProtocolePoste.version,
        'version': versionApp,
        'schema': schemaVersion,
        'heure': DateTime.now().add(decalageHorloge).millisecondsSinceEpoch,
        'poste': idPoste,
        'nom': nomPoste,
      });
    } on ConnexionPosteException {
      await canal.fermer();
      // Le serveur coupe sans répondre quand il ne peut pas déchiffrer.
      throw const ConnexionPosteException(
          'Connexion refusée : vérifiez le code de connexion affiché sur le '
          'PC admin.',
          definitive: true);
    }
    if (reponse['erreur'] != null) {
      await canal.fermer();
      throw ConnexionPosteException(reponse['erreur'] as String,
          definitive: true);
    }
    lectureSeule.value = reponse['lectureSeule'] == true;
    // Seulement maintenant : le code a prouvé que c'est bien notre PC.
    adresseActuelle.value = adresse;
  }

  /// Retourne l'utilisateur connecté, ou lève avec le motif du refus.
  Future<UserEntity> connecterVendeur(
      String identifiant, String motDePasse) async {
    if (etat.value != EtatLiaison.connecte) {
      throw const ConnexionPosteException(
          'PC admin injoignable pour le moment. Réessayez dans un instant.');
    }
    final user = await _connexion(identifiant, motDePasse);
    _identifiants = (identifiant, motDePasse);
    sessionTerminee.value = null;
    return user;
  }

  Future<UserEntity> _connexion(String identifiant, String motDePasse) async {
    final reponse = await _demander({
      'type': 'connexion',
      'identifiant': identifiant,
      'motDePasse': motDePasse,
    });
    final refus = reponse['refus'] ?? reponse['erreur'];
    if (refus != null) {
      throw ConnexionPosteException(refus as String, definitive: true);
    }
    lectureSeule.value = reponse['lectureSeule'] == true;
    final u = (reponse['utilisateur'] as Map).cast<String, Object?>();
    return UserEntity(
      id: u['id'] as int,
      nom: u['nom'] as String,
      login: u['login'] as String,
      role: u['role'] as String,
      actif: true,
      dateCreation:
          DateTime.fromMillisecondsSinceEpoch(u['dateCreation'] as int),
    );
  }

  Future<void> deconnecterVendeur() async {
    _identifiants = null;
    _base = null;
    if (_pret.isCompleted) _pret = Completer();
    try {
      await _demander({'type': 'deconnexion'});
    } catch (_) {}
  }

  /// `logo` / `signature` / `cachet` → `{extension, octets}`.
  Future<Map<String, Object?>> imagesEntreprise() async {
    final reponse = await _demander({'type': 'images'});
    return (reponse['images'] as Map? ?? const {}).cast<String, Object?>();
  }

  Future<void> arreter() async {
    _arrete = true;
    _identifiants = null;
    _base = null;
    etat.value = EtatLiaison.arrete;
    if (!_pret.isCompleted) {
      _pret.future.ignore();
      _pret.completeError(_perdue);
    }
    await _canal?.fermer();
  }

  // ── Messages ────────────────────────────────────────────────────

  void _recevoir(MessageCanal m) {
    if (m.session != null) {
      if (m.session == _session) _versDrift?.add(m.contenu);
      return;
    }
    final c = m.controle;
    switch (c['type']) {
      case 'reponse':
        // La session de base est préparée ICI, avant tout autre message :
        // ceux de Drift suivent immédiatement cette réponse.
        if (c['session'] != null) _ouvrirBase(c['session'] as int);
        final attente = _demandes.remove(c['id']);
        if (attente != null && !attente.isCompleted) attente.complete(c);
      case 'maj':
        _modifications.add((c['tables'] as List).cast<String>().toSet());
      case 'fin':
        _identifiants = null;
        sessionTerminee.value = c['motif'] as String?;
    }
  }

  Future<Map<String, Object?>> _demander(Map<String, Object?> message) async {
    final canal = _canal;
    if (canal == null || canal.estFerme) throw _perdue;
    final id = ++_numeroDemande;
    final attente = _demandes[id] = Completer();
    try {
      canal.envoyerControle({...message, 'id': id});
      return await attente.future.timeout(const Duration(seconds: 15),
          onTimeout: () => throw const ConnexionPosteException(
              'Le PC admin ne répond pas.'));
    } finally {
      _demandes.remove(id);
    }
  }

  void _ouvrirBase(int session) {
    final canal = _canal!;
    _session = session;
    unawaited(_versDrift?.close());
    final entrant = _versDrift = StreamController<Object?>();
    final sortant = StreamController<Object?>();
    sortant.stream.listen((message) {
      if (!canal.estFerme) canal.envoyerBase(session, message);
    });
    // La variante asynchrone conseillée par Drift ne sert qu'à découvrir
    // le dialecte SQL du serveur, qui est toujours SQLite ici.
    // ignore: deprecated_member_use
    _base = remote(StreamChannel(entrant.stream, sortant.sink));
    if (!_pret.isCompleted) _pret.complete();
  }

  // ── Coupures ────────────────────────────────────────────────────

  void _surCoupure(CanalChiffre canal) {
    if (canal != _canal) return;
    _base = null;
    _session = -1;
    unawaited(_versDrift?.close());
    _versDrift = null;
    if (_pret.isCompleted && !_arrete) _pret = Completer();
    for (final d in _demandes.values.toList()) {
      if (!d.isCompleted) d.completeError(_perdue);
    }
    _demandes.clear();
    // Encore jamais connecté : l'appelant de [ouvrir] gère l'erreur.
    if (_arrete || etat.value != EtatLiaison.connecte) return;
    etat.value = EtatLiaison.reconnexion;
    unawaited(_reconnecter());
  }

  Future<void> _reconnecter() async {
    if (_reconnexionEnCours) return;
    _reconnexionEnCours = true;
    try {
      for (var essai = 0; !_arrete; essai++) {
        try {
          await _ouvrirCanal(
              essai % 4 == 3 ? await _chercherAutreAdresse() : null);
          final identifiants = _identifiants;
          if (identifiants != null) {
            try {
              await _connexion(identifiants.$1, identifiants.$2);
            } on ConnexionPosteException catch (e) {
              if (!e.definitive) rethrow;
              _identifiants = null;
              sessionTerminee.value = e.message;
            }
          }
          if (_canal!.estFerme) continue;
          if (_arrete) return;
          probleme.value = null;
          etat.value = EtatLiaison.connecte;
          // Rattrape tout ce qui a changé pendant la coupure.
          _modifications.add(const {});
          return;
        } catch (e) {
          if (_arrete) return;
          if (e is ConnexionPosteException) probleme.value = e.message;
          await Future.delayed(
              Duration(milliseconds: essai < 5 ? 500 * (essai + 1) : 3000));
        }
      }
    } finally {
      _reconnexionEnCours = false;
    }
  }

  Future<String?> _chercherAutreAdresse() async {
    final trouves = await Decouverte.chercher();
    return trouves
        .where((t) => t.port == port && t.adresse != adresseActuelle.value)
        .firstOrNull
        ?.adresse;
  }

  // ── Accès à la base (utilisé par ExecuteurPoste) ────────────────

  Future<DatabaseConnection> base() async {
    final base = _base;
    if (base != null) return base;
    await _pret.future.timeout(attenteMax,
        onTimeout: () => throw const ConnexionPosteException(
            'Connexion au PC admin perdue. Votre saisie est conservée : '
            'réessayez dès que la connexion revient.'));
    return _base ?? (throw _perdue);
  }

  /// Vrai si [connexion] n'est plus la liaison active : une erreur
  /// obtenue avec elle vient de la coupure, pas de la base.
  bool estPerimee(DatabaseConnection connexion) =>
      !identical(connexion, _base) || (_canal?.estFerme ?? true);

  /// Après une coupure pendant la validation : est-elle passée ?
  Future<bool> transactionValidee(String id) async {
    await base();
    final reponse = await _demander({'type': 'transaction', 'transaction': id});
    return reponse['validee'] == true;
  }
}

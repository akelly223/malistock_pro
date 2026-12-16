import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';

import 'package:drift/drift.dart';
import 'package:drift/remote.dart';
import 'package:path/path.dart' as p;
import 'package:stream_channel/stream_channel.dart';

import '../../data/local/database.dart';
import '../constants/app_identity.dart';
import '../constants/db_constants.dart';
import '../licence/licence_write_guard.dart';
import '../utils/password_hasher.dart';
import 'canal_chiffre.dart';
import 'garde_poste_vendeur.dart';
import 'protocole_poste.dart';

/// Un poste vendeur vu depuis le PC admin.
class PosteConnecte {
  final String id;
  final String nom;
  final String adresse;
  final DateTime depuis;
  final String? vendeur;

  const PosteConnecte({
    required this.id,
    required this.nom,
    required this.adresse,
    required this.depuis,
    this.vendeur,
  });
}

/// Serveur intégré au PC admin : donne aux postes vendeurs un accès
/// contrôlé à la base du `.mstk` ouvert. Chaque poste a sa propre session
/// Drift, son propre garde ([GardePosteVendeur]) et ses propres
/// transactions ; SQLite les exécute les unes après les autres.
class ServeurPostes {
  ServeurPostes._(this._db, this._http, this._code, this._surChangement,
      this._surEcriturePoste);

  final AppDatabase _db;
  final HttpServer _http;
  final String _code;
  final void Function() _surChangement;
  final void Function(Set<String> tables)? _surEcriturePoste;
  final Set<_SessionPoste> _sessions = {};
  RawDatagramSocket? _decouverte;
  StreamSubscription<void>? _ecouteBase;
  bool _arrete = false;

  /// Dernières transactions validées, pour répondre à un poste coupé au
  /// moment exact de la validation : « ma vente est-elle passée ? ».
  final LinkedHashSet<String> _validees = LinkedHashSet();
  static const _maxValidees = 2000;

  final Map<String, _Essais> _essais = {};

  int get port => _http.port;

  List<PosteConnecte> get postes => [
        for (final s in _sessions)
          if (s.identifie)
            PosteConnecte(
              id: s.idPoste,
              nom: s.nomPoste,
              adresse: s.adresse,
              depuis: s.depuis,
              vendeur: s.utilisateur?.nom,
            ),
      ];

  static Future<ServeurPostes> demarrer({
    required AppDatabase db,
    required String code,
    required void Function() surChangement,
    void Function(Set<String> tables)? surEcriturePoste,
    int port = ProtocolePoste.port,
    bool decouverte = true,
  }) async {
    // Force l'ouverture (et les migrations) avant le premier poste.
    await db.customSelect('SELECT 1').get();
    final http = await HttpServer.bind(InternetAddress.anyIPv4, port);
    final serveur =
        ServeurPostes._(db, http, code, surChangement, surEcriturePoste);
    http.listen(serveur._accepter, onError: (_) {});
    serveur._ecouteBase = db.tableUpdates().listen(serveur._diffuser);
    if (decouverte) await serveur._ouvrirDecouverte();
    return serveur;
  }

  /// Annule les opérations en cours des postes et libère le port. À
  /// appeler AVANT de fermer la base.
  Future<void> arreter() async {
    if (_arrete) return;
    _arrete = true;
    _decouverte?.close();
    await _ecouteBase?.cancel();
    await Future.wait([for (final s in _sessions.toList()) s.couper()]);
    await _http.close(force: true);
  }

  Future<void> deconnecter(String idPoste) async {
    for (final s in _sessions.toList()) {
      if (s.idPoste == idPoste) {
        await s.terminer('Poste déconnecté par l\'administrateur.');
      }
    }
  }

  Future<void> _accepter(HttpRequest requete) async {
    if (_arrete || !WebSocketTransformer.isUpgradeRequest(requete)) {
      requete.response.statusCode = HttpStatus.notFound;
      await requete.response.close();
      return;
    }
    final adresse = requete.connectionInfo?.remoteAddress.address ?? 'inconnue';
    WebSocket? ws;
    try {
      ws = await WebSocketTransformer.upgrade(requete,
          compression: CompressionOptions.compressionOff);
      ws.pingInterval = ProtocolePoste.ping;
      final canal = await CanalChiffre.accepter(ws, _code)
          .timeout(const Duration(seconds: 10));
      final session = _SessionPoste(this, canal, adresse);
      _sessions.add(session);
      unawaited(canal.ferme.then((_) async {
        _sessions.remove(session);
        await session.fermerBase();
        if (!_arrete) _surChangement();
      }));
      session.ecouter();
    } catch (_) {
      await ws?.close();
    }
  }

  void _noterValidation(String id) {
    _validees.add(id);
    if (_validees.length > _maxValidees) _validees.remove(_validees.first);
  }

  /// Écriture d'un poste : signalée à la base du PC admin, ce qui
  /// rafraîchit ses écrans, déclenche l'auto-sauvegarde ET prévient les
  /// autres postes (via [_diffuser]).
  void _ecritureDePoste(Set<String> tables) {
    if (_arrete) return;
    _db.notifyUpdates({for (final t in tables) TableUpdate(t)});
    _surEcriturePoste?.call(tables);
  }

  void _diffuser(Set<TableUpdate> modifications) {
    final tables = modifications.map((m) => m.table).toSet().toList();
    // Un compte désactivé ou modifié doit perdre l'accès tout de suite.
    final comptes = tables.contains('users');
    for (final s in _sessions.toList()) {
      if (s.utilisateur == null) continue;
      if (comptes) unawaited(s.verifierCompte());
      s.envoyer({'type': 'maj', 'tables': tables});
    }
  }

  // ── Découverte sur le réseau local ──────────────────────────────

  static const questionDecouverte = 'MALISTOCK-PRO?';
  static const reponseDecouverte = 'MALISTOCK-PRO!';

  Future<void> _ouvrirDecouverte() async {
    try {
      final socket = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4, ProtocolePoste.portDecouverte);
      _decouverte = socket;
      socket.listen((evenement) {
        if (evenement != RawSocketEvent.read) return;
        final recu = socket.receive();
        if (recu == null) return;
        if (String.fromCharCodes(recu.data) != questionDecouverte) return;
        final reponse = '$reponseDecouverte|$port|${Platform.localHostname}';
        socket.send(reponse.codeUnits, recu.address, recu.port);
      }, onError: (_) {});
    } catch (_) {
      // Port déjà pris : l'adresse IP reste saisissable à la main.
    }
  }

  // ── Connexion d'un vendeur ──────────────────────────────────────

  Future<(User?, String?)> _authentifier(
      String identifiant, String motDePasse) async {
    final cle = identifiant.trim().toLowerCase();
    final essais = _essais.putIfAbsent(cle, _Essais.new);
    if (essais.bloqueJusqua?.isAfter(DateTime.now()) ?? false) {
      return (null, 'Trop de tentatives échouées. Réessayez dans un moment.');
    }
    final user = await _db.usersDao.getUserByLogin(identifiant.trim());
    final valide =
        user != null && await _verifier(motDePasse, user.motDePasseHash);
    if (!valide || !user.actif) {
      if (++essais.nombre >= 5) {
        essais
          ..nombre = 0
          ..bloqueJusqua = DateTime.now().add(const Duration(seconds: 30));
      }
      return (null, 'Identifiant ou mot de passe incorrect.');
    }
    _essais.remove(cle);
    if (user.role != DbConstants.roleEmploye) {
      return (
        null,
        'Ce PC est un poste vendeur : connectez-vous avec un compte employé. '
            'Le compte administrateur s\'utilise sur le PC admin.'
      );
    }
    return (user, null);
  }

  /// PBKDF2 est volontairement lent : hors de l'isolate de l'interface,
  /// sinon l'écran de l'admin se figerait à chaque connexion d'un
  /// vendeur. Statique pour ne rien capturer d'autre que les arguments.
  static Future<bool> _verifier(String motDePasse, String hash) =>
      Isolate.run(() => PasswordHasher.verify(motDePasse, hash));

  /// Logo, signature et cachet, pour imprimer depuis les postes.
  Future<Map<String, Object?>> _imagesEntreprise() async {
    final reglages = await _db.select(_db.appSettings).get();
    if (reglages.isEmpty) return const {};
    Future<Map<String, Object?>?> lire(String? chemin) async {
      if (chemin == null) return null;
      final fichier = File(chemin);
      if (!await fichier.exists() || await fichier.length() > 5 << 20) {
        return null;
      }
      return {
        'extension': p.extension(chemin),
        'octets': await fichier.readAsBytes(),
      };
    }

    return {
      'logo': await lire(reglages.first.logoPath),
      'signature': await lire(reglages.first.signaturePath),
      'cachet': await lire(reglages.first.cachetPath),
    };
  }
}

class _Essais {
  int nombre = 0;
  DateTime? bloqueJusqua;
}

class _SessionPoste {
  _SessionPoste(this._serveur, this._canal, this.adresse);

  final ServeurPostes _serveur;
  final CanalChiffre _canal;
  final String adresse;
  final DateTime depuis = DateTime.now();

  bool identifie = false;
  String idPoste = '';
  String nomPoste = '';
  User? utilisateur;

  int _numeroSession = 0;
  GardePosteVendeur? _garde;
  DriftServer? _drift;
  StreamController<Object?>? _versDrift;

  void ecouter() {
    _canal.messages.listen((m) {
      if (m.session == null) {
        unawaited(_controle(m.controle));
      } else if (m.session == _numeroSession) {
        _versDrift?.add(m.contenu);
      }
    });
    // Un client qui ne se présente pas n'occupe pas de place.
    final limite = Timer(const Duration(seconds: 10), () {
      if (!identifie) _canal.fermer();
    });
    unawaited(_canal.ferme.then((_) => limite.cancel()));
  }

  void envoyer(Map<String, Object?> message) {
    if (_canal.estFerme) return;
    try {
      _canal.envoyerControle(message);
    } catch (_) {}
  }

  /// Met fin à la session du vendeur, qui devra se reconnecter.
  Future<void> terminer(String motif) async {
    envoyer({'type': 'fin', 'motif': motif});
    await couper();
  }

  /// Coupe la liaison ; le poste se reconnectera tout seul.
  Future<void> couper() async {
    await fermerBase();
    await _canal.fermer();
  }

  Future<void> _controle(Map<String, Object?> m) async {
    final reponse = <String, Object?>{'type': 'reponse', 'id': m['id']};
    try {
      if (!identifie && m['type'] != 'bonjour') {
        await _canal.fermer();
        return;
      }
      switch (m['type']) {
        case 'bonjour':
          reponse.addAll(_bonjour(m));
        case 'connexion':
          reponse.addAll(await _connexion(
              m['identifiant'] as String, m['motDePasse'] as String));
        case 'deconnexion':
          await fermerBase();
          utilisateur = null;
          _serveur._surChangement();
        case 'transaction':
          reponse['validee'] = _serveur._validees.contains(m['transaction']);
        case 'images' when utilisateur != null:
          reponse['images'] = await _serveur._imagesEntreprise();
        default:
          reponse['erreur'] = 'Demande non reconnue.';
      }
    } catch (e) {
      reponse['erreur'] = 'Erreur du PC admin : $e';
    }
    envoyer(reponse);
  }

  Map<String, Object?> _bonjour(Map<String, Object?> m) {
    if (m['version'] != AppIdentity.version ||
        m['schema'] != _serveur._db.schemaVersion ||
        m['protocole'] != ProtocolePoste.version) {
      return {
        'erreur': 'Versions différentes : ce poste a la version '
            '${m['version']}, le PC admin la version ${AppIdentity.version}. '
            'Installez la même version de MaliStock Pro partout.',
      };
    }
    final ecart = DateTime.now()
        .difference(DateTime.fromMillisecondsSinceEpoch(m['heure'] as int))
        .abs();
    if (ecart > ProtocolePoste.ecartHorlogeMax) {
      return {
        'erreur': 'L\'heure de ce PC est décalée de ${ecart.inMinutes} minutes '
            'par rapport au PC admin. Corrigez la date et l\'heure de '
            'Windows : les ventes seraient mal datées.',
      };
    }
    idPoste = m['poste'] as String;
    nomPoste = m['nom'] as String;
    identifie = true;
    // Reconnexion après une coupure : l'ancienne liaison du même poste est
    // forcément morte, on libère ses transactions sans attendre le ping.
    for (final autre in _serveur._sessions.toList()) {
      if (autre != this && autre.idPoste == idPoste) {
        unawaited(autre.couper());
      }
    }
    _serveur._surChangement();
    return {'ok': true, 'lectureSeule': LicenceWriteGuard.lectureSeule};
  }

  Future<Map<String, Object?>> _connexion(
      String identifiant, String motDePasse) async {
    await fermerBase();
    utilisateur = null;
    final (user, erreur) =
        await _serveur._authentifier(identifiant, motDePasse);
    if (user == null) {
      _serveur._surChangement();
      return {'refus': erreur};
    }
    if (_canal.estFerme) return const {};
    utilisateur = user;
    _ouvrirBase(user.id);
    _serveur._surChangement();
    return {
      'session': _numeroSession,
      'lectureSeule': LicenceWriteGuard.lectureSeule,
      'utilisateur': {
        'id': user.id,
        'nom': user.nom,
        'login': user.login,
        'role': user.role,
        'dateCreation': user.dateCreation.millisecondsSinceEpoch,
      },
    };
  }

  void _ouvrirBase(int utilisateurId) {
    final session = ++_numeroSession;
    final garde = _garde = GardePosteVendeur(
      utilisateurId: utilisateurId,
      surEcriture: _serveur._ecritureDePoste,
      surValidation: _serveur._noterValidation,
      surBlocage: couper,
    );
    final entrant = _versDrift = StreamController<Object?>();
    final sortant = StreamController<Object?>();
    // Asynchrone : le premier message de Drift part donc toujours APRÈS
    // la réponse qui annonce le numéro de session au poste.
    final attente = Completer<void>();
    scheduleMicrotask(() => Timer.run(attente.complete));
    sortant.stream.asyncMap((message) async {
      await attente.future;
      return message;
    }).listen((message) {
      if (session != _numeroSession || _canal.estFerme) return;
      try {
        _canal.envoyerBase(session, message);
      } catch (_) {}
    });
    final drift = _drift = DriftServer(
      _serveur._db.executor.interceptWith(garde),
      closeConnectionAfterShutdown: false,
    );
    unawaited(drift.serve(StreamChannel(entrant.stream, sortant.sink)));
  }

  Future<void> fermerBase() async {
    final garde = _garde;
    final drift = _drift;
    final versDrift = _versDrift;
    _garde = null;
    _drift = null;
    _versDrift = null;
    _numeroSession++;
    await garde?.fermer();
    unawaited(versDrift?.close());
    unawaited(drift?.shutdown());
  }

  Future<void> verifierCompte() async {
    final avant = utilisateur;
    if (avant == null) return;
    final actuel = await _serveur._db.usersDao.getUserById(avant.id);
    if (actuel == null ||
        !actuel.actif ||
        actuel.role != DbConstants.roleEmploye ||
        actuel.motDePasseHash != avant.motDePasseHash) {
      await terminer('Votre compte a été modifié par l\'administrateur. '
          'Reconnectez-vous.');
    }
  }
}

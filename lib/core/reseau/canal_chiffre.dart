import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show StandardMessageCodec;

import '../container/mstk_crypto_windows_native.dart';
import 'protocole_poste.dart';

/// Message reçu : `session == null` pour un message de contrôle,
/// sinon une requête de base de données de la session indiquée.
class MessageCanal {
  final int? session;
  final Object? contenu;
  const MessageCanal(this.session, this.contenu);

  Map<String, Object?> get controle =>
      (contenu as Map).cast<String, Object?>();
}

/// WebSocket dont chaque message est chiffré et authentifié
/// (AES-256-GCM) : sur le Wi-Fi de la boutique, personne ne peut lire
/// les ventes, ni en injecter, sans le code de connexion.
///
/// Les clés viennent du code de connexion ET de deux valeurs aléatoires
/// renouvelées à chaque connexion, une clé par sens. Chaque message porte
/// un numéro qui doit être exactement le suivant : un message rejoué,
/// supprimé ou déplacé coupe la connexion.
class CanalChiffre {
  final WebSocket _ws;
  final Uint8List _cleEnvoi;
  final Uint8List _cleReception;
  final Stream<Object?> _entrant;
  int _numeroEnvoi = 0;
  int _numeroReception = 0;

  final _messages = StreamController<MessageCanal>();
  final _fermeture = Completer<void>();

  static const _codec = StandardMessageCodec();
  static const _tailleTag = 16;

  CanalChiffre._(
      this._ws, this._entrant, this._cleEnvoi, this._cleReception) {
    _entrant.listen(
      (brut) {
        if (_fermeture.isCompleted) return;
        try {
          _messages.add(_dechiffrer(brut));
        } catch (_) {
          fermer();
        }
      },
      onError: (_) => fermer(),
      onDone: fermer,
      cancelOnError: true,
    );
    unawaited(_ws.done.then((_) => fermer(), onError: (_) => fermer()));
  }

  Stream<MessageCanal> get messages => _messages.stream;
  Future<void> get ferme => _fermeture.future;
  bool get estFerme => _fermeture.isCompleted;

  /// Côté poste vendeur.
  static Future<CanalChiffre> initier(WebSocket ws, String code) async {
    final entrant = ws.asBroadcastStream();
    final aleaClient = _alea();
    final reponse = entrant.first;
    ws.add(aleaClient);
    final aleaServeur = _verifierAlea(await reponse);
    final (cs, sc) = _deriver(code, aleaClient, aleaServeur);
    return CanalChiffre._(ws, entrant, cs, sc);
  }

  /// Côté PC admin.
  static Future<CanalChiffre> accepter(WebSocket ws, String code) async {
    final entrant = ws.asBroadcastStream();
    final aleaClient = _verifierAlea(await entrant.first);
    final aleaServeur = _alea();
    final (cs, sc) = _deriver(code, aleaClient, aleaServeur);
    // Écoute AVANT d'envoyer : le client peut répondre aussitôt.
    final canal = CanalChiffre._(ws, entrant, sc, cs);
    ws.add(aleaServeur);
    return canal;
  }

  void envoyerControle(Map<String, Object?> message) => _envoyer(null, message);

  void envoyerBase(int session, Object? message) => _envoyer(session, message);

  void _envoyer(int? session, Object? contenu) {
    if (estFerme) {
      throw const ConnexionPosteException('Connexion au PC admin perdue.');
    }
    final octets = _codec.encodeMessage([session, contenu])!;
    final numero = _numeroEnvoi++;
    final (chiffre, tag) = MstkCryptoWindowsNative.chiffrer(
      cle: _cleEnvoi,
      nonce: _nonce(numero),
      clair: Uint8List.sublistView(octets),
    );
    final trame = Uint8List(8 + tag.length + chiffre.length)
      ..setRange(8, 8 + tag.length, tag)
      ..setRange(8 + tag.length, 8 + tag.length + chiffre.length, chiffre);
    ByteData.sublistView(trame).setUint64(0, numero);
    _ws.add(trame);
  }

  MessageCanal _dechiffrer(Object? brut) {
    final trame = _octets(brut);
    final numero = ByteData.sublistView(trame).getUint64(0);
    if (numero != _numeroReception) {
      throw const FormatException('numéro de message inattendu');
    }
    final clair = MstkCryptoWindowsNative.dechiffrer(
      cle: _cleReception,
      nonce: _nonce(numero),
      tag: Uint8List.fromList(trame.sublist(8, 8 + _tailleTag)),
      ciphertext: Uint8List.fromList(trame.sublist(8 + _tailleTag)),
    );
    _numeroReception++;
    final decode =
        _codec.decodeMessage(ByteData.sublistView(clair)) as List<Object?>;
    return MessageCanal(decode[0] as int?, decode[1]);
  }

  Future<void> fermer() async {
    if (_fermeture.isCompleted) return;
    _fermeture.complete();
    unawaited(_messages.close());
    try {
      await _ws.close().timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  // ── Outils ──────────────────────────────────────────────────────

  static Uint8List _alea() {
    final r = Random.secure();
    return Uint8List.fromList(List.generate(32, (_) => r.nextInt(256)));
  }

  static Uint8List _octets(Object? brut) {
    if (brut is Uint8List) return brut;
    if (brut is List<int>) return Uint8List.fromList(brut);
    throw const FormatException('message binaire attendu');
  }

  static Uint8List _verifierAlea(Object? brut) {
    final octets = _octets(brut);
    if (octets.length != 32) throw const FormatException('ouverture invalide');
    return octets;
  }

  static Uint8List _nonce(int numero) {
    final nonce = Uint8List(12);
    ByteData.sublistView(nonce).setUint64(4, numero);
    return nonce;
  }

  /// HKDF-SHA256 (RFC 5869), un bloc de 32 octets par sens.
  static (Uint8List, Uint8List) _deriver(
      String code, Uint8List aleaClient, Uint8List aleaServeur) {
    final prk = Hmac(sha256, [...aleaClient, ...aleaServeur])
        .convert(utf8.encode(code))
        .bytes;
    Uint8List cle(String sens) => Uint8List.fromList(Hmac(sha256, prk).convert([
          ...utf8.encode('malistock-poste-v${ProtocolePoste.version}:$sens'),
          1,
        ]).bytes);
    return (cle('client-serveur'), cle('serveur-client'));
  }
}

import 'dart:async';
import 'dart:io';

import 'protocole_poste.dart';
import 'serveur_postes.dart';

class PcAdminTrouve {
  final String nom;
  final String adresse;
  final int port;
  const PcAdminTrouve(this.nom, this.adresse, this.port);
}

/// Recherche et description du réseau local.
abstract final class Decouverte {
  /// Demande à tout le réseau local quels PC admin sont présents.
  static Future<List<PcAdminTrouve>> chercher(
      {Duration duree = const Duration(seconds: 2)}) async {
    final trouves = <String, PcAdminTrouve>{};
    final RawDatagramSocket socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    } catch (_) {
      return const [];
    }
    socket.broadcastEnabled = true;
    socket.listen((e) {
      if (e != RawSocketEvent.read) return;
      final recu = socket.receive();
      if (recu == null) return;
      final morceaux = String.fromCharCodes(recu.data).split('|');
      if (morceaux.length != 3 ||
          morceaux[0] != ServeurPostes.reponseDecouverte) {
        return;
      }
      final port = int.tryParse(morceaux[1]);
      if (port == null) return;
      trouves[recu.address.address] =
          PcAdminTrouve(morceaux[2], recu.address.address, port);
    }, onError: (_) {});

    final question = ServeurPostes.questionDecouverte.codeUnits;
    // L'adresse de diffusion générale ne part que sur UNE carte réseau :
    // on vise aussi chaque réseau local du PC (Wi-Fi ET câble).
    final cibles = {
      '255.255.255.255',
      for (final ip in await adressesLocales())
        '${ip.substring(0, ip.lastIndexOf('.'))}.255',
    };
    for (var i = 0; i < 2; i++) {
      for (final cible in cibles) {
        try {
          socket.send(question, InternetAddress(cible),
              ProtocolePoste.portDecouverte);
        } catch (_) {}
      }
      await Future.delayed(duree ~/ 2);
    }
    socket.close();
    return trouves.values.toList();
  }

  /// Adresses IPv4 de ce PC, les plus probables d'une boutique d'abord.
  static Future<List<String>> adressesLocales() async {
    try {
      final interfaces = await NetworkInterface.list(
          type: InternetAddressType.IPv4, includeLinkLocal: false);
      return [
        for (final i in interfaces)
          for (final a in i.addresses)
            if (!a.isLoopback) a.address,
      ]..sort((a, b) => _rang(a).compareTo(_rang(b)));
    } catch (_) {
      return const [];
    }
  }

  static int _rang(String ip) => ip.startsWith('192.168.')
      ? 0
      : ip.startsWith('10.')
          ? 1
          : 2;
}

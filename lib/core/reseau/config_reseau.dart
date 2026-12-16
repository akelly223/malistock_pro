import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'protocole_poste.dart';

/// Réglage d'un PC utilisé comme poste vendeur.
class ConfigPosteVendeur {
  final String adresse;
  final int port;
  final String code;

  /// Identité de ce PC, stable d'un lancement à l'autre.
  final String idPoste;

  const ConfigPosteVendeur({
    required this.adresse,
    required this.code,
    required this.idPoste,
    this.port = ProtocolePoste.port,
  });

  static String nouvelId() => const Uuid().v4();
}

/// Réglage du serveur sur le PC admin.
class ConfigServeur {
  final bool actif;
  final String code;
  const ConfigServeur({required this.actif, required this.code});
}

/// Rôle de CE PC dans le réseau de la boutique. Rangé hors du `.mstk` :
/// c'est une propriété de l'ordinateur, pas des données du commerce.
abstract final class ConfigReseau {
  static Future<File> _fichier(String nom) async =>
      File(p.join((await getApplicationSupportDirectory()).path, nom));

  static Future<Map<String, dynamic>?> _lire(String nom) async {
    try {
      return jsonDecode(await (await _fichier(nom)).readAsString())
          as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _ecrire(String nom, Map<String, Object?> valeur) async {
    final fichier = await _fichier(nom);
    await fichier.create(recursive: true);
    await fichier.writeAsString(jsonEncode(valeur), flush: true);
  }

  static const _poste = 'poste_vendeur.json';
  static const _serveur = 'serveur_postes.json';

  static Future<ConfigPosteVendeur?> lirePoste() async {
    final m = await _lire(_poste);
    if (m == null) return null;
    final adresse = m['adresse'], code = m['code'], id = m['id'];
    if (adresse is! String || code is! String || id is! String) return null;
    return ConfigPosteVendeur(
      adresse: adresse,
      code: code,
      idPoste: id,
      port: m['port'] as int? ?? ProtocolePoste.port,
    );
  }

  static Future<void> enregistrerPoste(ConfigPosteVendeur c) =>
      _ecrire(_poste, {
        'adresse': c.adresse,
        'port': c.port,
        'code': c.code,
        'id': c.idPoste,
      });

  static Future<void> oublierPoste() async {
    final fichier = await _fichier(_poste);
    if (await fichier.exists()) await fichier.delete();
  }

  static Future<ConfigServeur> lireServeur() async {
    final m = await _lire(_serveur);
    final code = m?['code'];
    if (code is String && ProtocolePoste.codeValide(code)) {
      return ConfigServeur(actif: m!['actif'] == true, code: code);
    }
    return ConfigServeur(actif: false, code: ProtocolePoste.genererCode());
  }

  static Future<void> enregistrerServeur(ConfigServeur c) =>
      _ecrire(_serveur, {'actif': c.actif, 'code': c.code});
}

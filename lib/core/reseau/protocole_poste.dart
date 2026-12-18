import 'dart:math';

/// Constantes et petits types partagés entre le PC admin (serveur) et
/// les postes vendeurs.
abstract final class ProtocolePoste {
  static const int port = 47800;
  static const int portDecouverte = 47801;

  /// À augmenter si le format des échanges change.
  static const int version = 1;

  static const Duration ping = Duration(seconds: 8);

  /// Écart d'horloge toléré : la date d'une vente est celle du poste.
  static const Duration ecartHorlogeMax = Duration(minutes: 5);

  /// Alphabet du code de connexion, sans caractères ambigus (0/O, 1/I).
  static const _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static const longueurCode = 16;

  /// 16 caractères parmi 32 = 80 bits : impossible à deviner.
  static String genererCode() {
    final alea = Random.secure();
    return List.generate(
        longueurCode, (_) => _alphabet[alea.nextInt(_alphabet.length)]).join();
  }

  /// « abcd-efgh ... » → « ABCDEFGH... ».
  static String normaliserCode(String saisi) =>
      saisi.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');

  static bool codeValide(String code) =>
      code.length == longueurCode &&
      code.split('').every(_alphabet.contains);

  /// Par groupes de 4, plus simple à recopier.
  static String formaterCode(String code) => [
        for (var i = 0; i < code.length; i += 4)
          code.substring(i, min(i + 4, code.length))
      ].join('-');
}

/// Refus ou panne de connexion, avec un message affichable tel quel.
class ConnexionPosteException implements Exception {
  final String message;

  /// Vrai si réessayer ne sert à rien (mauvais code, versions
  /// différentes...), faux pour une simple coupure.
  final bool definitive;

  const ConnexionPosteException(this.message, {this.definitive = false});

  @override
  String toString() => message;
}

import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/reseau/connexion_poste.dart';
import '../../domain/entities/app_settings.dart';
import '../../domain/entities/user.dart';
import '../../domain/repositories/auth_repository.dart';
import '../../domain/repositories/settings_repository.dart';
import 'auth_repository_impl.dart';
import 'settings_repository_impl.dart';

/// Connexion depuis un poste vendeur : le mot de passe est vérifié par le
/// PC admin, aucun mot de passe haché ne circule.
class AuthRepositoryPoste extends AuthRepositoryImpl
    implements AuthRepository {
  final ConnexionPoste _connexion;
  AuthRepositoryPoste(super.db, this._connexion);

  @override
  Future<UserEntity?> login(String loginUser, String motDePasse) =>
      _connexion.connecterVendeur(loginUser, motDePasse);

  /// Les comptes se créent sur le PC admin, jamais ici.
  @override
  Future<bool> hasAnyAdmin() async => true;
}

/// Paramètres lus sur le PC admin. Logo, signature et cachet y sont des
/// fichiers : ils sont copiés dans un dossier temporaire de ce PC pour
/// pouvoir imprimer.
class SettingsRepositoryPoste extends SettingsRepositoryImpl
    implements SettingsRepository {
  final ConnexionPoste _connexion;
  SettingsRepositoryPoste(super.db, this._connexion);

  Map<String, String> _copie = const {};

  @override
  Future<AppSettingsEntity> getSettings() async {
    final r = await super.getSettings();
    if ([r.logoPath, r.signaturePath, r.cachetPath].any((c) => c != null)) {
      try {
        _copie = await _copierImages();
      } catch (_) {
        // Une impression avec l'ancien logo (ou sans logo) vaut mieux
        // qu'une impression impossible.
      }
    } else {
      _copie = const {};
    }
    final fichiers = _copie;
    return AppSettingsEntity(
      nomEntreprise: r.nomEntreprise,
      telephone: r.telephone,
      adresse: r.adresse,
      email: r.email,
      slogan: r.slogan,
      commentairePiedDePage: r.commentairePiedDePage,
      nif: r.nif,
      rccm: r.rccm,
      ifu: r.ifu,
      tvaActive: r.tvaActive,
      tauxTva: r.tauxTva,
      devise: r.devise,
      logoPath: fichiers['logo'],
      signaturePath: fichiers['signature'],
      cachetPath: fichiers['cachet'],
    );
  }

  Future<Map<String, String>> _copierImages() async {
    final images = await _connexion.imagesEntreprise();
    final dossier = Directory(
        p.join(Directory.systemTemp.path, 'malistock_poste_images'));
    await dossier.create(recursive: true);
    final resultat = <String, String>{};
    for (final nom in const ['logo', 'signature', 'cachet']) {
      final image = images[nom];
      if (image is! Map) continue;
      final extension = image['extension'] as String;
      if (!RegExp(r'^\.\w{1,5}$').hasMatch(extension)) continue;
      final fichier = File(p.join(dossier.path, '$nom$extension'));
      await fichier.writeAsBytes((image['octets'] as List).cast<int>());
      resultat[nom] = fichier.path;
    }
    return resultat;
  }
}

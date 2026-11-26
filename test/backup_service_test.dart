import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'package:malistock_pro/core/container/mstk_exceptions.dart';
import 'package:malistock_pro/core/container/mstk_header.dart';
import 'package:malistock_pro/core/container/temp_workspace_service.dart';
import 'package:malistock_pro/core/services/backup_service.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempPath;
  _FakePathProvider(this.tempPath);

  @override
  Future<String?> getTemporaryPath() async => tempPath;
}

/// Contenu SQLite factice mais reconnaissable : l'en-tête "SQLite
/// format 3" ne doit JAMAIS apparaître en clair dans une sauvegarde.
final _octetsSqlite = 'SQLite format 3\u0000 CLIENT SECRET Moussa 777'.codeUnits;

bool _contient(List<int> botte, List<int> aiguille) {
  outer:
  for (var i = 0; i <= botte.length - aiguille.length; i++) {
    for (var j = 0; j < aiguille.length; j++) {
      if (botte[i + j] != aiguille[j]) continue outer;
    }
    return true;
  }
  return false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory racine;
  late Directory travail;
  late String cheminMstk;

  setUp(() async {
    racine = await Directory.systemTemp.createTemp('backup_service_test_');
    PathProviderPlatform.instance =
        _FakePathProvider(p.join(racine.path, 'tmp_provider'));
    travail = Directory(p.join(racine.path, 'travail'))..createSync();
    File(p.join(travail.path, 'malistock_pro.sqlite'))
        .writeAsBytesSync(_octetsSqlite);
    Directory(p.join(travail.path, 'logo')).createSync();
    File(p.join(travail.path, 'logo', 'logo.png')).writeAsBytesSync([7, 7, 7]);
    cheminMstk = p.join(racine.path, 'Boutique.mstk');
  });

  tearDown(() async {
    if (await racine.exists()) await racine.delete(recursive: true);
  });

  test('refuse de sauvegarder sans mot de passe', () async {
    for (final mdp in [null, '']) {
      final r = await BackupService.exporterSauvegarde(
          dossierTravail: travail, cheminMstk: cheminMstk, motDePasse: mdp);
      expect(r.succes, isFalse);
      expect(r.motDePasseManquant, isTrue);
    }
    expect(BackupService.dossierParDefaut(cheminMstk).existsSync(), isFalse);
  });

  test('sauvegarde = fichier .mstkbak chiffré, rien de lisible en clair',
      () async {
    final r = await BackupService.exporterSauvegarde(
        dossierTravail: travail,
        cheminMstk: cheminMstk,
        motDePasse: 'MotDePasse123');
    expect(r.succes, isTrue, reason: r.message);

    final fichier = File(r.filePath!);
    expect(p.dirname(fichier.path),
        BackupService.dossierParDefaut(cheminMstk).path);
    expect(fichier.path.endsWith('.mstkbak'), isTrue);

    final octets = fichier.readAsBytesSync();
    final entete = MstkHeader.decode(octets);
    expect(entete.motDePasseRequis, isTrue);
    expect(entete.kdfId, MstkHeader.kdfPbkdf2);
    expect(_contient(octets, 'SQLite format 3'.codeUnits), isFalse);
    expect(_contient(octets, 'Moussa'.codeUnits), isFalse);
    expect(_contient(octets, 'PK'.codeUnits + [3, 4]), isFalse,
        reason: 'aucune signature ZIP en clair');

    expect(await BackupService.exigeMotDePasse(fichier.path), isTrue);
    expect(await BackupService.listerSauvegardes(cheminMstk), hasLength(1));
  });

  test('restauration : bon mot de passe → contenu identique ; mauvais → refus',
      () async {
    final r = await BackupService.exporterSauvegarde(
        dossierTravail: travail,
        cheminMstk: cheminMstk,
        motDePasse: 'MotDePasse123');

    await expectLater(
      BackupService.preparerRestauration(r.filePath!, motDePasse: 'faux'),
      throwsA(isA<MstkAuthentificationException>()),
    );
    await expectLater(
      BackupService.preparerRestauration(r.filePath!),
      throwsA(isA<MstkAuthentificationException>()),
    );

    final dossier = await BackupService.preparerRestauration(r.filePath!,
        motDePasse: 'MotDePasse123');
    addTearDown(() => TempWorkspaceService.supprimerDossier(dossier));
    expect(File(p.join(dossier.path, 'malistock_pro.sqlite')).readAsBytesSync(),
        _octetsSqlite);
    expect(File(p.join(dossier.path, 'logo', 'logo.png')).readAsBytesSync(),
        [7, 7, 7]);
  });

  test('anciennes sauvegardes .zip en clair : chiffrées puis supprimées, '
      'et jamais incluses dans la nouvelle sauvegarde', () async {
    final ancien = Directory(p.join(travail.path, 'sauvegardes'))..createSync();
    final zip = ZipEncoder().encode(Archive()
      ..addFile(ArchiveFile(
          'malistock_pro.sqlite', _octetsSqlite.length, _octetsSqlite)))!;
    final ancienZip = File(p.join(ancien.path, 'sauvegarde_2025-01-02_0930.zip'))
      ..writeAsBytesSync(zip);
    ancienZip.setLastModifiedSync(DateTime(2025, 1, 2, 9, 30));

    final r = await BackupService.exporterSauvegarde(
        dossierTravail: travail,
        cheminMstk: cheminMstk,
        motDePasse: 'MotDePasse123');
    expect(r.succes, isTrue, reason: r.message);
    expect(ancien.existsSync(), isFalse,
        reason: 'les anciens zip en clair doivent disparaître');

    final liste = await BackupService.listerSauvegardes(cheminMstk);
    expect(liste, hasLength(2));
    for (final f in liste) {
      expect(_contient(f.readAsBytesSync(), 'SQLite format 3'.codeUnits),
          isFalse);
    }

    // L'ancienne sauvegarde convertie se restaure avec le mot de passe.
    final convertie =
        liste.firstWhere((f) => f.path.contains('2025-01-02_093000'));
    final dossier = await BackupService.preparerRestauration(convertie.path,
        motDePasse: 'MotDePasse123');
    addTearDown(() => TempWorkspaceService.supprimerDossier(dossier));
    expect(File(p.join(dossier.path, 'malistock_pro.sqlite')).existsSync(),
        isTrue);
  });

  test('ancienne sauvegarde .zip : la garde "zip slip" rejette les entrées '
      'hors du dossier', () async {
    final zip = ZipEncoder().encode(Archive()
      ..addFile(ArchiveFile(
          'malistock_pro.sqlite', _octetsSqlite.length, _octetsSqlite))
      ..addFile(ArchiveFile('../evil_outside.txt', 5, 'PWNED'.codeUnits)))!;
    final chemin = p.join(racine.path, 'malicious.zip');
    File(chemin).writeAsBytesSync(zip);

    expect(await BackupService.exigeMotDePasse(chemin), isFalse);
    final dossier = await BackupService.preparerRestauration(chemin);
    addTearDown(() => TempWorkspaceService.supprimerDossier(dossier));

    expect(File(p.join(dossier.path, 'malistock_pro.sqlite')).existsSync(),
        isTrue);
    expect(File(p.join(dossier.parent.path, 'evil_outside.txt')).existsSync(),
        isFalse);
  });

  test('fichier sans base MaliStock → SauvegardeInvalideException', () async {
    final zip = ZipEncoder()
        .encode(Archive()..addFile(ArchiveFile('autre.txt', 1, [1])))!;
    final chemin = p.join(racine.path, 'pas_une_sauvegarde.zip');
    File(chemin).writeAsBytesSync(zip);
    await expectLater(BackupService.preparerRestauration(chemin),
        throwsA(isA<SauvegardeInvalideException>()));
  });

  test('remplacerContenu remplace tout le dossier de travail', () async {
    final source = Directory(p.join(racine.path, 'source'))..createSync();
    File(p.join(source.path, 'malistock_pro.sqlite')).writeAsBytesSync([42]);
    File(p.join(travail.path, 'malistock_pro.sqlite-wal'))
        .writeAsBytesSync([0]);

    await BackupService.remplacerContenu(source: source, cible: travail);

    expect(File(p.join(travail.path, 'malistock_pro.sqlite')).readAsBytesSync(),
        [42]);
    expect(Directory(p.join(travail.path, 'logo')).existsSync(), isFalse);
    expect(File(p.join(travail.path, 'malistock_pro.sqlite-wal')).existsSync(),
        isFalse);
  });
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:malistock_pro/core/constants/app_identity.dart';
import 'package:malistock_pro/core/import/column_detector.dart';
import 'package:malistock_pro/core/import/file_parser.dart';
import 'package:malistock_pro/core/import/import_config.dart';
import 'package:malistock_pro/core/import/import_field.dart';

/// Ligne à colonnes alignées, comme un export Sage (sans séparateur).
String _ligne(String code, String nom, String abrege) =>
    '${code.padRight(17)}${nom.padRight(35)}${'40100000'.padRight(13)}'
    '${abrege.padRight(73)}${'MALI'.padRight(22)}             ';

void main() {
  late Directory dossier;

  setUp(() => dossier = Directory.systemTemp.createTempSync('import_fixe'));
  tearDown(() => dossier.deleteSync(recursive: true));

  Future<String> ecrire(String nom, String contenu) async {
    final f = File('${dossier.path}/$nom');
    await f.writeAsString(contenu);
    return f.path;
  }

  group('fichier à colonnes alignées sans titres', () {
    late String chemin;

    setUp(() async {
      final lignes = [
        _ligne('AAA', 'ALPHA ET FRERE', 'ALPHA ET FRERE'),
        _ligne('BB', 'BETA COULIBALY', 'BETA COULIBAL'),
        _ligne('GAM', 'GAMMA SARL', 'GAMMA SARL'),
      ];
      chemin = await ecrire('fournisseurs.csv', '${lignes.join('\r\n')}\r\n');
    });

    test('découpe les colonnes et garde la première ligne', () async {
      final fichier = await FileParser.parse(chemin);

      expect(fichier.sansEntete, isTrue);
      expect(fichier.headers.length, 5);
      expect(fichier.rows.length, 3);
      expect(fichier.rows.first.take(2), ['AAA', 'ALPHA ET FRERE']);
    });

    test('trouve la colonne du nom complet, pas le code ni le pays', () async {
      final fichier = await FileParser.parse(chemin);

      final mapping = ColumnDetector.detectSansEntete(
          fichier.rows, ImportConfig.fournisseurs.availableFields);

      expect(mapping[1], ImportField.nom);
      expect(mapping.values.where((f) => f == ImportField.nom).length, 1);
      // Le numéro de compte, identique partout, n'est pas un téléphone.
      expect(mapping.values, isNot(contains(ImportField.telephone)));
    });
  });

  test('reconnaît un téléphone dans un fichier sans titres', () {
    final mapping = ColumnDetector.detectSansEntete([
      ['Alpha', '76 12 34 56'],
      ['Beta', '65 98 76 54'],
    ], ImportConfig.clients.availableFields);

    expect(mapping[0], ImportField.nom);
    expect(mapping[1], ImportField.telephone);
  });

  test('un fichier aligné avec titres garde sa ligne de titres', () async {
    final chemin = await ecrire(
      'avec_titres.txt',
      'Code     Nom              Telephone\n'
          'AAA      Alpha Sarl       76123456\n'
          'BB       Beta             65987654\n',
    );

    final fichier = await FileParser.parse(chemin);

    expect(fichier.sansEntete, isFalse);
    expect(fichier.headers, ['Code', 'Nom', 'Telephone']);
    expect(fichier.rows.length, 2);
  });

  test('un code égal à un alias ne passe pas pour une ligne de titres',
      () async {
    final chemin = await ecrire(
      'code_alias.txt',
      'PA       Pierre Alpha\nBB       Beta Sarl\n',
    );

    final fichier = await FileParser.parse(chemin);

    expect(fichier.sansEntete, isTrue);
    expect(fichier.rows.length, 2);
  });

  test('un vrai CSV à point-virgule reste lu comme avant', () async {
    final chemin = await ecrire(
      'normal.csv',
      'Nom;Telephone\nAlpha;76123456\nBeta;65987654\n',
    );

    final fichier = await FileParser.parse(chemin);

    expect(fichier.sansEntete, isFalse);
    expect(fichier.headers, ['Nom', 'Telephone']);
    expect(fichier.rows.length, 2);
  });

  test('une simple liste de noms reste une seule colonne', () async {
    final chemin = await ecrire(
      'liste.txt',
      'Nom\nAlpha Sarl\nBeta Coulibaly\n',
    );

    final fichier = await FileParser.parse(chemin);

    expect(fichier.headers, ['Nom']);
    expect(fichier.rows.length, 2);
  });

  test('la version affichée correspond à celle de pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final version =
        RegExp(r'^version:\s*([^+\s]+)', multiLine: true).firstMatch(pubspec);

    expect(AppIdentity.version, version!.group(1));
  });
}

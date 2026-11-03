import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:malistock_pro/data/local/database.dart';

/// Migration v21 → v22 : une base existante (sans colonne code_barres)
/// gagne la colonne et l'index unique, sans perte de données.
void main() {
  test('v21 → v22 ajoute code_barres + index unique, articles conservés',
      () async {
    final dir = await Directory.systemTemp.createTemp('barcode_migration');
    addTearDown(() => dir.delete(recursive: true));
    final fichier = File('${dir.path}/base.sqlite');

    // Base v22 neuve, puis ramenée à l'état d'une base v21.
    var db = AppDatabase.withExecutor(NativeDatabase(fichier));
    await db.customStatement(
        "INSERT INTO articles (code, nom, prix_vente) VALUES ('ART-1', 'Livre existant', 3000)");
    await db.customStatement('DROP INDEX ux_articles_code_barres');
    await db.customStatement('ALTER TABLE articles DROP COLUMN code_barres');
    await db.customStatement('PRAGMA user_version = 21');
    await db.close();

    db = AppDatabase.withExecutor(NativeDatabase(fichier));
    addTearDown(db.close);

    final colonnes = await db
        .customSelect("SELECT name FROM pragma_table_info('articles')")
        .map((r) => r.read<String>('name'))
        .get();
    expect(colonnes, contains('code_barres'));

    final index = await db
        .customSelect(
            "SELECT name FROM sqlite_master WHERE type='index' AND name='ux_articles_code_barres'")
        .get();
    expect(index, hasLength(1));

    final existant = await db.articlesDao.getArticleByCode('ART-1');
    expect(existant?.nom, 'Livre existant');
    expect(existant?.codeBarres, isNull);
  });
}

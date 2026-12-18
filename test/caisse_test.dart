import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:malistock_pro/core/permissions/permissions.dart';
import 'package:malistock_pro/core/reseau/connexion_poste.dart';
import 'package:malistock_pro/core/reseau/executeur_poste.dart';
import 'package:malistock_pro/core/reseau/protocole_poste.dart';
import 'package:malistock_pro/core/reseau/serveur_postes.dart';
import 'package:malistock_pro/core/services/caisse_pdf_service.dart';
import 'package:malistock_pro/core/utils/password_hasher.dart';
import 'package:malistock_pro/data/local/database.dart';
import 'package:malistock_pro/data/repositories/caisse_repository.dart';
import 'package:malistock_pro/data/repositories/commercial_document_repository_impl.dart';
import 'package:malistock_pro/data/repositories/payment_repository_impl.dart';
import 'package:malistock_pro/domain/entities/caisse.dart';
import 'package:malistock_pro/domain/entities/document_input.dart';
import 'package:malistock_pro/domain/entities/document_type.dart';
import 'package:malistock_pro/presentation/caisse/caisse_screen.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late AppDatabase db;
  late CaisseRepository caisse;
  late CommercialDocumentRepositoryImpl ventes;
  late int magasin;
  late int riz;
  late int client;
  late int patron;
  late int awa;

  setUp(() async {
    db = AppDatabase.withExecutor(NativeDatabase.memory());
    caisse = CaisseRepository(db);
    ventes = CommercialDocumentRepositoryImpl(db);
    magasin =
        await db.into(db.stores).insert(StoresCompanion.insert(nom: 'B'));
    riz = await db.into(db.articles).insert(
        ArticlesCompanion.insert(code: 'RIZ', nom: 'Riz', prixVente: 10000));
    await db.articlesDao
        .adjustStock(articleId: riz, storeId: magasin, delta: 100);
    client =
        await db.into(db.clients).insert(ClientsCompanion.insert(nom: 'C'));
    Future<int> compte(String login, String role) =>
        db.usersDao.createUser(UsersCompanion.insert(
            nom: login,
            login: login,
            motDePasseHash: PasswordHasher.hash('1234'),
            role: role));
    patron = await compte('patron', 'admin');
    awa = await compte('awa', 'employe');
  });

  tearDown(() async {
    Permissions.posteVendeur = false;
    await db.close();
  });

  DocumentInput entree(double q, {int? auteur}) => DocumentInput(
        type: DocumentType.facture,
        clientId: client,
        storeId: magasin,
        dateDocument: DateTime.now(),
        createdById: auteur ?? awa,
        createdByNom: 'x',
        lignes: [
          DocumentLigneInput(
              articleId: riz,
              articleCode: 'RIZ',
              articleNom: 'Riz',
              quantite: q,
              prixUnitaireHt: 10000,
              tauxTva: 0),
        ],
      );

  Future<int> vendre(double q, double paye, String mode,
          {CommercialDocumentRepositoryImpl? depuis, int? auteur}) =>
      (depuis ?? ventes).creerVenteRapide(entree(q, auteur: auteur),
          montantPayeInitial: paye,
          modePaiementInitial: mode,
          userId: auteur ?? awa,
          userNom: 'x');

  Future<void> ouvrir(int user, [double fond = 0]) =>
      caisse.ouvrir(userId: user, userNom: 'u$user', fondInitial: fond);
  Future<CaisseSessionEntity> lire(int user) async =>
      (await caisse.getCaisseOuverte(user))!;

  test('espèces, mobile money, crédit, dette, monnaie rendue', () async {
    await ouvrir(awa, 5000);
    await vendre(1, 10000, 'especes');
    await vendre(2, 20000, 'orange_money');
    await vendre(1, 4000, 'especes'); // reste 6 000 à crédit
    await vendre(1, 0, 'especes'); // tout à crédit : aucun mouvement
    await vendre(1, 12000, 'especes'); // 2 000 de monnaie rendue

    var c = await lire(awa);
    expect(c.mouvements, hasLength(4));
    expect(c.totauxParMode, {'especes': 24000, 'orange_money': 20000});
    expect(c.especesAttendues, 29000);

    await PaymentRepositoryImpl(db).registerPaymentForClientDebt(
        clientId: client, montant: 16000, modePaiement: 'especes', userId: awa);
    c = await lire(awa);
    expect(c.especesAttendues, 45000);
    expect(c.mouvements.first.type, TypeMouvementCaisse.encaissement);
  });

  test('trop-perçu rendu et annulation sortent avec le bon mode', () async {
    await ouvrir(awa);
    final id = await vendre(3, 30000, 'orange_money');
    await ventes.modifierVente(id, entree(2), userId: awa, userNom: 'x');
    expect((await lire(awa)).totauxParMode, {'orange_money': 20000});

    // Annulée par le patron : l'argent sort de la caisse qui l'a reçu.
    await ouvrir(patron);
    await ventes.annuler(id, userId: patron, userNom: 'p', motif: 'erreur');
    expect((await lire(awa)).totauxParMode, {'orange_money': 0});
    expect((await lire(patron)).mouvements, isEmpty);
    await expectLater(
        ventes.annuler(id, userId: patron, userNom: 'p', motif: 'encore'),
        throwsException);
  });

  test('vente annulée après clôture : sort de la caisse de qui annule',
      () async {
    await ouvrir(awa);
    final id = await vendre(1, 10000, 'especes');
    await caisse.cloturer(userId: awa, especesComptees: 10000);
    await ouvrir(patron, 50000);
    await ventes.annuler(id, userId: patron, userNom: 'p', motif: 'retour');
    expect((await lire(patron)).especesAttendues, 40000);
  });

  test('clôture : écart figé, une seule caisse ouverte à la fois', () async {
    await ouvrir(awa, 5000);
    await expectLater(ouvrir(awa), throwsException);
    await vendre(1, 10000, 'especes');
    await caisse.mouvementManuel(
        userId: awa, sortie: true, montant: 3000, libelle: 'sachets');
    final c = await caisse.cloturer(
        userId: awa, especesComptees: 11500, note: 'monnaie');
    expect(c.especesAttendues, 12000);
    expect(c.ecart, -500);
    expect(c.estOuverte, isFalse);
    expect(await caisse.getCaisseOuverte(awa), isNull);
    await expectLater(
        caisse.cloturer(userId: awa, especesComptees: 0), throwsException);
    await ouvrir(awa);
    expect(await caisse.getCaissesDuJour(DateTime.now()), hasLength(2));
    expect(await caisse.getCaissesOubliees(), isEmpty);
  });

  test('PC unique sans caisse ouverte : rien ne change', () async {
    final id = await vendre(1, 10000, 'especes');
    await ventes.annuler(id, userId: awa, userNom: 'x', motif: 'm');
    expect(await db.select(db.caisseMouvements).get(), isEmpty);
  });

  test('poste vendeur : pas d\'encaissement sans caisse, rien n\'est écrit',
      () async {
    Permissions.posteVendeur = true;
    await expectLater(
        vendre(1, 10000, 'especes'), throwsA(isA<CaisseFermeeException>()));
    expect(await db.select(db.commercialDocuments).get(), isEmpty);
    expect(await db.articlesDao.getStockForArticleInStore(riz, magasin), 100);
  });

  test('on n\'encaisse pas plus que le reste à payer', () async {
    final id = await vendre(1, 6000, 'especes');
    Future<void> payer(double m) => ventes.enregistrerPaiement(
        id,
        DocumentPaiementInput(
            montant: m, datePaiement: DateTime.now(), modePaiement: 'especes'),
        userId: awa,
        userNom: 'x');
    await expectLater(payer(5000), throwsException);
    await payer(4000);
    await expectLater(payer(1), throwsException);
  });

  test('par le réseau : caisse complète, et pas celle d\'un autre', () async {
    final code = ProtocolePoste.genererCode();
    final serveur = await ServeurPostes.demarrer(
        db: db, code: code, surChangement: () {}, port: 0, decouverte: false);
    final liaison = ConnexionPoste(
        adresse: '127.0.0.1',
        port: serveur.port,
        code: code,
        idPoste: 'p1',
        schemaVersion: db.schemaVersion);
    await liaison.ouvrir();
    await liaison.connecterVendeur('awa', '1234');
    final distante = AppDatabase.withExecutor(ExecuteurPoste(liaison));
    addTearDown(() async {
      await distante.close();
      await liaison.arreter();
      await serveur.arreter();
    });

    final maCaisse = CaisseRepository(distante);
    await maCaisse.ouvrir(userId: awa, userNom: 'Awa', fondInitial: 1000);
    final aDistance = CommercialDocumentRepositoryImpl(distante);
    final id = await vendre(2, 20000, 'especes', depuis: aDistance);
    await aDistance.modifierVente(id, entree(1), userId: awa, userNom: 'x');
    expect((await maCaisse.getCaisseOuverte(awa))!.especesAttendues, 11000);

    await ouvrir(patron);
    await expectLater(
        maCaisse.cloturer(userId: patron, especesComptees: 0),
        throwsA(predicate((e) => '$e'.contains('réservée'))));
    expect(
        (await maCaisse.cloturer(userId: awa, especesComptees: 11000)).ecart,
        0);
  });

  test('migration v25 vers v26 : données conservées, caisse utilisable',
      () async {
    final dossier = await Directory.systemTemp.createTemp('caisse_v26_');
    final fichier = File('${dossier.path}/base.sqlite');
    var base = AppDatabase.withExecutor(NativeDatabase(fichier));
    final user = await base.usersDao.createUser(UsersCompanion.insert(
        nom: 'Awa', login: 'awa', motDePasseHash: 'x', role: 'employe'));
    await base.customStatement('DROP TABLE caisse_mouvements');
    await base.customStatement('DROP TABLE caisse_sessions');
    await base.customStatement('PRAGMA user_version = 25');
    await base.close();

    base = AppDatabase.withExecutor(NativeDatabase(fichier));
    addTearDown(() async {
      await base.close();
      await dossier.delete(recursive: true);
    });
    expect((await base.usersDao.getUserById(user))!.nom, 'Awa');
    final repo = CaisseRepository(base);
    await repo.ouvrir(userId: user, userNom: 'Awa', fondInitial: 500);
    expect((await repo.getCaisseOuverte(user))!.especesAttendues, 500);
    // L'index interdit aussi une deuxième caisse au niveau de la base.
    await expectLater(
        base.into(base.caisseSessions).insert(CaisseSessionsCompanion.insert(
            userId: user,
            userNom: 'Awa',
            fondInitial: const Value(0),
            dateOuverture: DateTime.now())),
        throwsA(anything));
  });

  test('rapport PDF et lecture des montants', () async {
    await ouvrir(awa, 5000);
    await vendre(1, 10000, 'especes');
    final c = await caisse.cloturer(
        userId: awa, especesComptees: 14000, note: 'à vérifier');
    final pdf = await CaissePdfService.construire(
        (nomEntreprise: 'Boutique', titre: 'Caisse', caisses: [c]));
    expect(String.fromCharCodes(pdf.take(4)), '%PDF');

    expect(lireMontant('25 000'), 25000);
    expect(lireMontant('25 000'), 25000);
    expect(lireMontant('-5'), isNull);
    expect(lireMontant('abc'), isNull);
  });
}

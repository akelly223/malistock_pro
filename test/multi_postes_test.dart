import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value, Variable, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:malistock_pro/core/constants/app_identity.dart';
import 'package:malistock_pro/core/reseau/connexion_poste.dart';
import 'package:malistock_pro/core/reseau/decouverte.dart';
import 'package:malistock_pro/core/reseau/executeur_poste.dart';
import 'package:malistock_pro/core/reseau/garde_poste_vendeur.dart';
import 'package:malistock_pro/core/reseau/protocole_poste.dart';
import 'package:malistock_pro/core/reseau/serveur_postes.dart';
import 'package:malistock_pro/core/utils/password_hasher.dart';
import 'package:malistock_pro/data/local/database.dart';
import 'package:malistock_pro/data/repositories/article_repository_impl.dart';
import 'package:malistock_pro/data/repositories/commercial_document_repository_impl.dart';
import 'package:malistock_pro/domain/entities/document_input.dart';
import 'package:malistock_pro/domain/entities/document_type.dart';
import 'package:malistock_pro/domain/exceptions/stock_insuffisant_exception.dart';

/// Relais TCP entre le poste et le PC admin, pour simuler un câble
/// débranché exactement quand on le souhaite.
class Cable {
  Cable._(this._ecoute, this._portAdmin);
  final ServerSocket _ecoute;
  final int _portAdmin;
  final _liaisons = <Socket>[];
  bool branche = true;

  /// Bloque seulement les réponses du PC admin.
  bool reponsesBloquees = false;

  int get port => _ecoute.port;

  static Future<Cable> tirer(int portAdmin) async {
    final cable = Cable._(
        await ServerSocket.bind(InternetAddress.loopbackIPv4, 0), portAdmin);
    cable._ecoute.listen(cable._relier);
    return cable;
  }

  Future<void> _relier(Socket poste) async {
    if (!branche) return poste.destroy();
    final admin =
        await Socket.connect(InternetAddress.loopbackIPv4, _portAdmin);
    _liaisons.addAll([poste, admin]);
    poste.listen(admin.add,
        onDone: admin.destroy, onError: (_) => admin.destroy());
    admin.listen((d) {
      if (!reponsesBloquees) poste.add(d);
    }, onDone: poste.destroy, onError: (_) => poste.destroy());
    poste.done.ignore();
    admin.done.ignore();
  }

  void debrancher() {
    branche = false;
    for (final s in _liaisons) {
      s.destroy();
    }
    _liaisons.clear();
  }

  void rebrancher() {
    branche = true;
    reponsesBloquees = false;
  }

  Future<void> retirer() async {
    debrancher();
    await _ecoute.close();
  }
}

void main() {
  // Un poste et l'admin ouvrent chacun leur AppDatabase, c'est voulu.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dossier;
  late AppDatabase admin;
  late ServeurPostes serveur;
  late String code;
  late int storeId;
  late int riz;
  late int awa;
  late int moussa;
  final connexions = <ConnexionPoste>[];
  final bases = <AppDatabase>[];

  setUp(() async {
    // Comme dans l'application : base sur disque, dans un autre isolate.
    dossier = await Directory.systemTemp.createTemp('multi_postes_');
    admin = AppDatabase.withExecutor(
        NativeDatabase.createInBackground(File('${dossier.path}/base.sqlite')));
    code = ProtocolePoste.genererCode();
    storeId = await admin
        .into(admin.stores)
        .insert(StoresCompanion.insert(nom: 'Boutique'));
    riz = await admin.into(admin.articles).insert(ArticlesCompanion.insert(
        code: 'RIZ',
        nom: 'Riz',
        prixVente: 10000,
        prixAchat: const Value(7000)));
    await admin.articlesDao
        .adjustStock(articleId: riz, storeId: storeId, delta: 200);
    Future<int> compte(String login, String role) =>
        admin.usersDao.createUser(UsersCompanion.insert(
            nom: login,
            login: login,
            motDePasseHash: PasswordHasher.hash('secret-$login'),
            role: role));
    await compte('patron', 'admin');
    awa = await compte('awa', 'employe');
    moussa = await compte('moussa', 'employe');
    serveur = await ServeurPostes.demarrer(
        db: admin, code: code, surChangement: () {}, port: 0, decouverte: false);
  });

  tearDown(() async {
    for (final c in connexions) {
      await c.arreter();
    }
    for (final b in bases) {
      await b.close();
    }
    connexions.clear();
    bases.clear();
    await serveur.arreter();
    await admin.close();
    await dossier.delete(recursive: true);
  });

  Future<(ConnexionPoste, AppDatabase)> poste(String login,
      {int? port, String? avecCode, String? id}) async {
    final c = ConnexionPoste(
      adresse: '127.0.0.1',
      port: port ?? serveur.port,
      code: avecCode ?? code,
      idPoste: id ?? 'poste-$login',
      nomPoste: 'PC $login',
      schemaVersion: admin.schemaVersion,
    );
    connexions.add(c);
    await c.ouvrir();
    await c.connecterVendeur(login, 'secret-$login');
    final base = AppDatabase.withExecutor(ExecuteurPoste(c));
    bases.add(base);
    return (c, base);
  }

  DocumentInput vente(int vendeur, double quantite) => DocumentInput(
        type: DocumentType.facture,
        storeId: storeId,
        dateDocument: DateTime.now(),
        createdById: vendeur,
        createdByNom: 'x',
        lignes: [
          DocumentLigneInput(
            articleId: riz,
            articleCode: 'RIZ',
            articleNom: 'Riz',
            quantite: quantite,
            prixUnitaireHt: 10000,
            tauxTva: 0,
          )
        ],
      );

  Future<int> vendre(AppDatabase base, int vendeur,
          {double quantite = 1, double paye = 10000}) =>
      CommercialDocumentRepositoryImpl(base).creerVenteRapide(
        vente(vendeur, quantite),
        montantPayeInitial: paye,
        modePaiementInitial: 'especes',
        userId: vendeur,
        userNom: 'x',
      );

  Future<double> stock() =>
      admin.articlesDao.getStockForArticleInStore(riz, storeId);
  Future<int> nbVentes() async =>
      (await admin.select(admin.commercialDocuments).get()).length;

  test('une vente faite sur un poste arrive chez l\'admin, coût compris',
      () async {
    final (_, base) = await poste('awa');
    await vendre(base, awa, quantite: 2);
    expect(await stock(), 198);
    final cout = await admin
        .customSelect('SELECT prix_revient_unitaire AS c FROM document_lines')
        .getSingle();
    expect(cout.data['c'], 7000);
  });

  test('deux postes vendent le dernier article : une seule vente passe',
      () async {
    await admin.articlesDao
        .adjustStock(articleId: riz, storeId: storeId, delta: -199);
    final (_, a) = await poste('awa');
    final (_, m) = await poste('moussa');
    var refus = 0;
    Future<void> tenter(AppDatabase b, int v) async {
      try {
        await vendre(b, v);
      } on StockInsuffisantException {
        refus++;
      }
    }

    await Future.wait([tenter(a, awa), tenter(m, moussa)]);
    expect(refus, 1);
    expect(await stock(), 0);
    expect(await nbVentes(), 1);
  });

  test('100 ventes simultanées (2 postes + admin) : numéros et stock exacts',
      () async {
    final (_, a) = await poste('awa');
    final (_, m) = await poste('moussa');
    await Future.wait([
      for (var i = 0; i < 100; i++)
        i % 3 == 0
            ? vendre(admin, awa)
            : i.isEven
                ? vendre(a, awa)
                : vendre(m, moussa),
    ]);
    final ventes = await admin.select(admin.commercialDocuments).get();
    expect(ventes, hasLength(100));
    expect(ventes.map((v) => v.numero).toSet(), hasLength(100));
    expect(await stock(), 100);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('deux encaissements simultanés de la même facture : rien de perdu',
      () async {
    final (_, a) = await poste('awa');
    final (_, m) = await poste('moussa');
    final id = await vendre(a, awa, paye: 0);
    Future<void> payer(AppDatabase b, int v) =>
        CommercialDocumentRepositoryImpl(b).enregistrerPaiement(
            id,
            DocumentPaiementInput(
                montant: 4000,
                datePaiement: DateTime.now(),
                modePaiement: 'especes'),
            userId: v,
            userNom: 'x');
    await Future.wait([payer(a, awa), payer(m, moussa)]);
    final doc = await admin.commercialDocumentsDao.getParId(id);
    expect(doc!.montantPaye, 8000);
  });

  test('câble débranché en pleine vente : annulée, les autres continuent',
      () async {
    final cable = await Cable.tirer(serveur.port);
    addTearDown(cable.retirer);
    final (_, a) = await poste('awa', port: cable.port);
    final (_, m) = await poste('moussa');

    final interrompue = a.transaction(() async {
      await a.articlesDao
          .adjustStock(articleId: riz, storeId: storeId, delta: -50);
      cable.debrancher();
      await Future.delayed(const Duration(milliseconds: 200));
      await a.select(a.stores).get();
    });
    await expectLater(interrompue, throwsA(isA<ConnexionPosteException>()));

    await vendre(m, moussa).timeout(const Duration(seconds: 5));
    expect(await stock(), 199);

    // Le poste revient tout seul, avec le même vendeur et la même base.
    cable.rebrancher();
    await vendre(a, awa);
    expect(await stock(), 198);
  });

  test('coupure juste après la validation : vente confirmée, pas de doublon',
      () async {
    final cable = await Cable.tirer(serveur.port);
    addTearDown(cable.retirer);
    final (_, a) = await poste('awa', port: cable.port);
    // Dès que la vente est validée chez l'admin, la réponse se perd.
    final sub = admin.tableUpdates().listen((_) {
      if (!cable.branche || cable.reponsesBloquees) return;
      cable.reponsesBloquees = true;
      Timer(const Duration(milliseconds: 100), () {
        cable.debrancher();
        cable.rebrancher();
      });
    });
    addTearDown(sub.cancel);

    await vendre(a, awa);
    await sub.cancel();
    expect(await nbVentes(), 1);
    expect(await stock(), 199);
  });

  test('connexions refusées : code, version, horloge, admin, mot de passe',
      () async {
    ConnexionPoste c({String? code_, String? version, Duration? decalage}) {
      final c = ConnexionPoste(
        adresse: '127.0.0.1',
        port: serveur.port,
        code: code_ ?? code,
        idPoste: 'p',
        schemaVersion: admin.schemaVersion,
        versionApp: version ?? AppIdentity.version,
        decalageHorloge: decalage ?? Duration.zero,
      );
      connexions.add(c);
      return c;
    }

    Matcher refus(String texte) => throwsA(isA<ConnexionPosteException>()
        .having((e) => e.message, 'message', contains(texte)));

    await expectLater(
        c(code_: ProtocolePoste.genererCode()).ouvrir(), refus('code'));
    await expectLater(c(version: '1.0.0').ouvrir(), refus('Versions'));
    await expectLater(
        c(decalage: const Duration(hours: 2)).ouvrir(), refus('heure'));
    final ok = c();
    await ok.ouvrir();
    await expectLater(
        ok.connecterVendeur('patron', 'secret-patron'), refus('employé'));
    await expectLater(ok.connecterVendeur('awa', 'faux'), refus('incorrect'));
    expect((await ok.connecterVendeur('awa', 'secret-awa')).id, awa);
  });

  test('prix d\'achat et mots de passe ne quittent pas le PC admin', () async {
    final (_, a) = await poste('awa');
    final article = await ArticleRepositoryImpl(a).getArticleById(riz);
    expect(article!.prixVente, 10000);
    expect(article.prixAchat, 0);
    final users = await a.select(a.users).get();
    expect(users.every((u) => u.motDePasseHash.isEmpty), isTrue);

    Future<void> refuse(String sql) => expectLater(
        a.customSelect(sql).get(),
        throwsA(predicate((e) => '$e'.contains('réservée'))));
    await refuse('SELECT prix_achat AS p FROM articles');
    await refuse('SELECT mot_de_passe_hash AS h FROM users');
    await refuse('SELECT * FROM suppliers');
    await refuse('SELECT * FROM purchases');
    await refuse('PRAGMA user_version');
  });

  test('écritures interdites refusées par le PC admin', () async {
    final (_, a) = await poste('awa');
    Future<void> refuse(Future<Object?> f) => expectLater(
        f, throwsA(predicate((e) => '$e'.contains('réservée'))));

    await refuse((a.update(a.articles)..where((x) => x.id.equals(riz)))
        .write(const ArticlesCompanion(prixVente: Value(1))));
    await refuse(a.clientsDao.createClient(ClientsCompanion.insert(nom: 'X')));
    await refuse(a.customStatement("UPDATE users SET role = 'admin'"));
    await refuse(a.customStatement('DROP TABLE articles'));
    await refuse(a.customStatement(
        'DELETE FROM drafts; DELETE FROM commercial_documents'));
    await refuse(a.customStatement('DELETE FROM document_lines'));

    final venteMoussa = await vendre(admin, moussa);
    await refuse(a.customStatement(
        'DELETE FROM document_lines WHERE document_id = ?', [venteMoussa]));
    await refuse(CommercialDocumentRepositoryImpl(a)
        .annuler(venteMoussa, userId: awa, userNom: 'x', motif: 'm'));
    expect(await stock(), 199);
  });

  test('un vendeur modifie sa propre vente', () async {
    final (_, a) = await poste('awa');
    final id = await vendre(a, awa);
    await CommercialDocumentRepositoryImpl(a)
        .modifierVente(id, vente(awa, 3), userId: awa, userNom: 'x');
    expect(await stock(), 197);
  });

  test('les autres postes sont prévenus, un compte désactivé est déconnecté',
      () async {
    final (_, a) = await poste('awa');
    final (cm, _) = await poste('moussa');
    final recu = cm.modifications
        .firstWhere((t) => t.contains('commercial_documents'));
    await vendre(a, awa);
    await recu.timeout(const Duration(seconds: 5));

    await admin.usersDao.deactivateUser(moussa);
    for (var i = 0; i < 50 && cm.sessionTerminee.value == null; i++) {
      await Future.delayed(const Duration(milliseconds: 50));
    }
    expect(cm.sessionTerminee.value, contains('modifié'));
  });

  test('un poste qui garde une vente ouverte sans répondre est libéré',
      () async {
    var bloque = false;
    final garde = GardePosteVendeur(
      utilisateurId: awa,
      surEcriture: (_) {},
      surValidation: (_) {},
      surBlocage: () => bloque = true,
      inactiviteMax: const Duration(milliseconds: 100),
    );
    final tx = garde.beginTransaction(admin.executor);
    await garde.ensureOpen(tx, admin);
    await Future.delayed(const Duration(milliseconds: 200));
    expect(bloque, isTrue);
    await garde.fermer();
    await vendre(admin, awa).timeout(const Duration(seconds: 5));
  });

  test('recherche du PC admin : chaque adresse voisine est interrogée', () {
    // Partage de connexion iPhone : réseau de 14 adresses seulement.
    final cibles = Decouverte.ciblesPour(['172.20.10.5']);
    expect(cibles, containsAll(['172.20.10.2', '172.20.10.14', '172.20.10.15']));
    expect(Decouverte.ciblesPour(const []), ['255.255.255.255']);
  });

  test('code de connexion : saisie tolérante', () {
    final c = ProtocolePoste.genererCode();
    final saisi = ProtocolePoste.formaterCode(c).toLowerCase();
    expect(ProtocolePoste.normaliserCode(' $saisi '), c);
    expect(ProtocolePoste.codeValide(c), isTrue);
    expect(ProtocolePoste.codeValide('ABC'), isFalse);
  });

  test('Variable.withInt fonctionne à travers le réseau', () async {
    final (_, a) = await poste('awa');
    final r = await a.customSelect('SELECT nom FROM articles WHERE id = ?',
        variables: [Variable.withInt(riz)]).getSingle();
    expect(r.data['nom'], 'Riz');
  });
}

import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:malistock_pro/app/providers/active_container_provider.dart';
import 'package:malistock_pro/app/providers/poste_vendeur_provider.dart';
import 'package:malistock_pro/app/providers/repository_providers.dart';
import 'package:malistock_pro/app/providers/serveur_postes_provider.dart';
import 'package:malistock_pro/app/providers/session_provider.dart';
import 'package:malistock_pro/core/permissions/permissions.dart';
import 'package:malistock_pro/core/reseau/config_reseau.dart';
import 'package:malistock_pro/core/reseau/connexion_poste.dart';
import 'package:malistock_pro/core/reseau/protocole_poste.dart';
import 'package:malistock_pro/core/utils/password_hasher.dart';
import 'package:malistock_pro/data/local/database.dart';
import 'package:malistock_pro/domain/entities/cart_item_input.dart';
import 'package:malistock_pro/domain/entities/document_input.dart';
import 'package:malistock_pro/domain/entities/document_type.dart';
import 'package:malistock_pro/domain/entities/remise_globale.dart';
import 'package:malistock_pro/presentation/alerts/providers/stock_alerts_provider.dart';
import 'package:malistock_pro/presentation/articles/providers/article_provider.dart';
import 'package:malistock_pro/presentation/auth/providers/auth_provider.dart';
import 'package:malistock_pro/presentation/caisse/providers/caisse_provider.dart';
import 'package:malistock_pro/presentation/clients/providers/client_provider.dart';
import 'package:malistock_pro/presentation/commercial_documents/providers/commercial_document_providers.dart';
import 'package:malistock_pro/presentation/debts/debts_list_screen.dart';
import 'package:malistock_pro/presentation/invoices/providers/invoice_provider.dart';
import 'package:malistock_pro/presentation/quotes/providers/quote_provider.dart';
import 'package:malistock_pro/presentation/receipts/payment_receipts_list_screen.dart';
import 'package:malistock_pro/presentation/settings/providers/settings_provider.dart';
import 'package:malistock_pro/presentation/stores/providers/store_provider.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _Chemins extends PathProviderPlatform with MockPlatformInterfaceMixin {
  final String racine;
  _Chemins(this.racine);
  @override
  Future<String?> getApplicationDocumentsPath() async => racine;
  @override
  Future<String?> getApplicationSupportPath() async => racine;
  @override
  Future<String?> getTemporaryPath() async => racine;
}

/// PC admin et poste vendeur complets, avec les vrais providers de
/// l'application : vérifie que le garde ne bloque aucun écran ni aucune
/// opération dont un vendeur a besoin.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // le binding de test coupe le réseau
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late Directory racine;
  late File mstk;
  late ProviderContainer admin;
  late ProviderContainer poste;
  late int riz;
  late int client;
  late int magasin;
  late int awa;

  setUp(() async {
    racine = await Directory.systemTemp.createTemp('mode_poste_');
    PathProviderPlatform.instance = _Chemins(racine.path);
    mstk = File(p.join(racine.path, 'boutique.mstk'));
    admin = ProviderContainer();
    await admin
        .read(activeContainerProvider.notifier)
        .creerNouveau(mstk, motDePasse: 'secret');
    final db = admin.read(databaseProvider);
    await db.select(db.stores).get();
    final magasins = await db.select(db.stores).get();
    magasin = magasins.isEmpty
        ? await db.into(db.stores).insert(StoresCompanion.insert(nom: 'B'))
        : magasins.first.id;
    riz = await db.into(db.articles).insert(ArticlesCompanion.insert(
        code: 'RIZ',
        nom: 'Riz',
        prixVente: 10000,
        prixAchat: const Value(7000)));
    await db.articlesDao
        .adjustStock(articleId: riz, storeId: magasin, delta: 100);
    client = await db
        .into(db.clients)
        .insert(ClientsCompanion.insert(nom: 'Client fidèle'));
    awa = await db.usersDao.createUser(UsersCompanion.insert(
        nom: 'Awa',
        login: 'awa',
        motDePasseHash: PasswordHasher.hash('1234'),
        role: 'employe'));
    final logo = File(p.join(racine.path, 'logo.png'))
      ..writeAsBytesSync([1, 2, 3]);
    await db.appSettingsDao
        .upsertSettings(nomEntreprise: 'Chez Awa', logoPath: logo.path);

    await admin.read(serveurPostesProvider.notifier).activer(true);
    expect(admin.read(serveurPostesProvider).erreur, isNull);

    poste = ProviderContainer();
    await poste.read(posteVendeurProvider.notifier).connecter(
          adresse: '127.0.0.1',
          port: ProtocolePoste.port,
          code: admin.read(serveurPostesProvider).code,
        );
    final user =
        await poste.read(authRepositoryProvider).login('awa', '1234');
    poste.read(sessionProvider.notifier).setUser(user!);
    await poste
        .read(caisseRepositoryProvider)
        .ouvrir(userId: awa, userNom: 'Awa', fondInitial: 0);
  });

  tearDown(() async {
    await poste.read(posteVendeurProvider.notifier).quitter();
    poste.dispose();
    await admin.read(activeContainerProvider.notifier).fermer();
    admin.dispose();
    Permissions.posteVendeur = false;
    await racine.delete(recursive: true);
  });

  Future<int> vendre({double paye = 0, double quantite = 1}) =>
      poste.read(commercialDocumentRepositoryProvider).creerVenteRapide(
            DocumentInput(
              type: DocumentType.facture,
              clientId: client,
              storeId: magasin,
              dateDocument: DateTime.now(),
              createdById: awa,
              createdByNom: 'Awa',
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
            ),
            montantPayeInitial: paye,
            modePaiementInitial: 'especes',
            userId: awa,
            userNom: 'Awa',
          );

  List<CartItemInput> panier(double q) => [
        CartItemInput(
            articleId: riz,
            articleNom: 'Riz',
            quantite: q,
            prixUnitaire: 10000),
      ];

  test('tous les écrans du vendeur se chargent', () async {
    final id = await vendre(paye: 4000);
    expect(await poste.read(hasAdminProvider.future), isTrue);
    expect(await poste.read(articlesListProvider.future), hasLength(1));
    await poste.read(filteredArticlesProvider.future);
    expect(await poste.read(articleSuggestionsProvider('RÎZ').future),
        hasLength(1));
    await poste.read(articlesRecentsProvider(awa).future);
    await poste.read(categoriesListProvider.future);
    await poste.read(stockAlertsProvider.future);
    expect(await poste.read(filteredClientsProvider.future), hasLength(1));
    await poste.read(clientByIdProvider(client).future);
    await poste.read(clientHistoriqueAchatsProvider(client).future);
    await poste.read(clientHistoriquePaiementsProvider(client).future);
    expect(await poste.read(clientsDebiteursProvider.future), hasLength(1));
    expect(await poste.read(facturesV2Provider.future), hasLength(1));
    await poste.read(documentParIdProvider(id).future);
    await poste.read(documentsEnfantsProvider(id).future);
    await poste.read(documentsParClientProvider(client).future);
    await poste.read(tvaRatesProvider.future);
    await poste.read(invoicesListProvider.future);
    await poste.read(storesListProvider.future);
    final caisse = await poste.read(maCaisseProvider.future);
    expect(caisse!.especesAttendues, 4000);
    expect(await poste.read(paymentReceiptsProvider.future), hasLength(1));
    final settings = await poste.read(appSettingsProvider.future);
    expect(settings.nomEntreprise, 'Chez Awa');
    expect(File(settings.logoPath!).readAsBytesSync(), [1, 2, 3]);
    expect(settings.logoPath, isNot(contains(racine.path)));
  });

  test('devis, conversion, modification, dette : tout passe', () async {
    final devis = poste.read(quoteRepositoryProvider);
    final id = await devis.createQuote(
        clientId: client, storeId: magasin, items: panier(2));
    await devis.updateQuote(
        quoteId: id, clientId: client, storeId: magasin, items: panier(3));
    await poste.read(quoteByIdProvider(id).future);
    await devis.getAllQuotes();
    final facture = await devis.convertToInvoice(id, userId: awa);
    await poste.read(invoiceByIdProvider(facture).future);
    await poste.read(invoicePaymentsProvider(facture).future);
    await poste.read(invoiceRepositoryProvider).updateInvoice(
        invoiceId: facture,
        clientId: client,
        storeId: magasin,
        modifieParUserId: awa,
        items: panier(1));
    await poste.read(paymentRepositoryProvider).registerPaymentForClientDebt(
        clientId: client,
        montant: 10000,
        modePaiement: 'especes',
        userId: awa);
    final apres =
        await admin.read(clientRepositoryProvider).getClientById(client);
    expect(apres!.detteTotale, 0);
  });

  test('brouillons séparés entre le poste et l\'admin', () async {
    Future<void> brouillon(ProviderContainer c, double q) =>
        c.read(draftServiceProvider).sauvegarderVente(
            panier: panier(q),
            clientId: null,
            storeId: magasin,
            remise: RemiseGlobale.zero);
    await brouillon(admin, 5);
    await brouillon(poste, 2);
    Future<double> lu(ProviderContainer c) async =>
        (await c.read(draftServiceProvider).chargerVente())!
            .panier
            .single
            .quantite;
    expect(await lu(admin), 5);
    expect(await lu(poste), 2);
    expect(await admin.read(draftServiceProvider).listerBrouillons(),
        hasLength(1));
    await poste.read(draftServiceProvider).supprimerTous();
    expect(await lu(admin), 5);
  });

  test('droits affichés sur un poste vendeur', () {
    final user = poste.read(sessionProvider);
    for (final ok in ['/ventes', '/factures-v2/new', '/quotes/new', '/debts',
      '/receipts/v2/1', '/clients/1', '/articles/1/edit']) {
      expect(Permissions.peutAccederRoute(user, ok), isTrue, reason: ok);
    }
    for (final non in ['/dashboard', '/clients/new', '/clients/1/edit',
      '/purchases', '/settings', '/licence', '/articles/new']) {
      expect(Permissions.peutAccederRoute(user, non), isFalse, reason: non);
    }
  });

  test('la vente d\'un poste est enregistrée dans le .mstk, et le poste '
      'reprend seul quand l\'admin rouvre son dossier', () async {
    await vendre(paye: 10000, quantite: 3);
    expect(admin.read(ecrituresPostesProvider).$1,
        contains('commercial_documents'));

    final notifier = admin.read(activeContainerProvider.notifier);
    await notifier.fermer();
    final liaison = poste.read(posteVendeurProvider)!;
    expect(liaison.etat.value, EtatLiaison.reconnexion);

    await notifier.ouvrir(mstk, motDePasse: 'secret');
    // Même vendeur, même base : l'opération attend puis aboutit.
    await vendre(paye: 10000);
    expect(poste.read(sessionProvider)?.id, awa);
    final db = admin.read(databaseProvider);
    expect(await db.articlesDao.getStockForArticleInStore(riz, magasin), 96);
  });

  test('réglage conservé pour le prochain démarrage', () async {
    final config = await ConfigReseau.lirePoste();
    expect(config!.adresse, '127.0.0.1');
    expect(config.code, admin.read(serveurPostesProvider).code);
    await poste.read(posteVendeurProvider.notifier).quitter();
    expect(await ConfigReseau.lirePoste(), isNull);
    expect(Permissions.posteVendeur, isFalse);
    expect(poste.read(sessionProvider), isNull);
  });
}

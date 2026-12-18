import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:malistock_pro/app/providers/serveur_postes_provider.dart';
import 'package:malistock_pro/app/providers/session_provider.dart';
import 'package:malistock_pro/core/permissions/permissions.dart';
import 'package:malistock_pro/core/reseau/serveur_postes.dart';
import 'package:malistock_pro/domain/entities/caisse.dart';
import 'package:malistock_pro/domain/entities/user.dart';
import 'package:malistock_pro/presentation/caisse/caisse_screen.dart';
import 'package:malistock_pro/presentation/caisse/providers/caisse_provider.dart';
import 'package:malistock_pro/presentation/reseau/connexion_poste_dialog.dart';
import 'package:malistock_pro/presentation/reseau/postes_vendeurs_onglet.dart';

class _Serveur extends ServeurPostesNotifier {
  _Serveur(super.ref) {
    state = EtatServeurPostes(
      active: true,
      enMarche: true,
      code: 'ABCDEFGHJKMNPQRS',
      postes: [
        PosteConnecte(
            id: '1',
            nom: 'PC-CAISSE-1',
            adresse: '192.168.1.12',
            depuis: DateTime(2026, 12, 16, 8),
            vendeur: 'Awa'),
      ],
    );
  }
  @override
  Future<void> charger() async {}
}

/// Les nouveaux écrans s'affichent sans erreur ni débordement, sur une
/// petite fenêtre comme sur une grande.
void main() {
  UserEntity compte(String role) => UserEntity(
      id: 1,
      nom: 'Awa',
      login: 'awa',
      role: role,
      actif: true,
      dateCreation: DateTime(2026));

  CaisseSessionEntity caisse({bool cloturee = false}) => CaisseSessionEntity(
        id: cloturee ? 2 : 1,
        userId: 1,
        userNom: 'Awa',
        fondInitial: 5000,
        dateOuverture: DateTime(2026, 12, 16, 8),
        dateCloture: cloturee ? DateTime(2026, 12, 16, 18) : null,
        especesComptees: cloturee ? 14500 : null,
        note: cloturee ? 'erreur de monnaie' : null,
        mouvements: [
          CaisseMouvementEntity(
              date: DateTime(2026, 12, 16, 9),
              type: TypeMouvementCaisse.vente,
              modePaiement: 'especes',
              montant: 10000,
              documentNumero: 'FAC-2026-0001'),
        ],
      );

  Future<void> afficher(WidgetTester tester, Widget ecran,
      {required String role,
      CaisseSessionEntity? maCaisse,
      Size taille = const Size(1000, 700)}) async {
    tester.view.physicalSize = taille;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sessionProvider.overrideWith(
            (ref) => SessionNotifier()..setUser(compte(role))),
        maCaisseProvider.overrideWith((ref) async => maCaisse),
        caissesDuJourProvider
            .overrideWith((ref) async => [caisse(), caisse(cloturee: true)]),
        caissesOublieesProvider.overrideWith((ref) async => const []),
        serveurPostesProvider.overrideWith(_Serveur.new),
      ],
      child: MaterialApp(home: ecran),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
  }

  tearDown(() => Permissions.posteVendeur = false);

  for (final taille in const [Size(700, 500), Size(1400, 900)]) {
    testWidgets('caisse, vendeur et admin ($taille)', (tester) async {
      await afficher(tester, const CaisseScreen(),
          role: 'employe', maCaisse: caisse(), taille: taille);
      expect(find.text('Clôturer ma caisse'), findsOneWidget);
      expect(find.text('Toutes les caisses'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await afficher(tester, const CaisseScreen(),
          role: 'admin', taille: taille);
      expect(find.text('Toutes les caisses'), findsOneWidget);
      expect(find.textContaining('Écart'), findsOneWidget);
    });

    testWidgets('paramètres des postes vendeurs ($taille)', (tester) async {
      await afficher(tester, const Scaffold(body: PostesVendeursOnglet()),
          role: 'admin', taille: taille);
      expect(find.text('ABCD-EFGH-JKMN-PQRS'), findsOneWidget);
      expect(find.text('Awa (PC-CAISSE-1)'), findsOneWidget);
    });
  }

  testWidgets('vente bloquée sans caisse, seulement sur un poste vendeur',
      (tester) async {
    const ecran = CaisseRequise(child: Scaffold(body: Text('VENTE')));
    await afficher(tester, ecran, role: 'employe');
    expect(find.text('VENTE'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    Permissions.posteVendeur = true;
    await afficher(tester, ecran, role: 'employe');
    expect(find.text('VENTE'), findsNothing);
    expect(find.text('Ouvrir ma caisse'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await afficher(tester, ecran, role: 'employe', maCaisse: caisse());
    expect(find.text('VENTE'), findsOneWidget);
  });

  testWidgets('connexion d\'un poste : code incomplet signalé',
      (tester) async {
    await tester.runAsync(() async {
      await afficher(tester, const ConnexionPosteDialog(), role: 'employe');
      await tester.enterText(find.byType(EditableText).first, '192.168.1.10');
      await tester.enterText(find.byType(EditableText).last, 'ABC');
      await tester.tap(find.text('Connecter'));
      await tester.pump();
      expect(find.textContaining('16 caractères'), findsOneWidget);
      await Future.delayed(const Duration(seconds: 3));
    });
  });
}

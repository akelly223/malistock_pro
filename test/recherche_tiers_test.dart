import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:malistock_pro/core/utils/recherche_texte.dart';
import 'package:malistock_pro/core/widgets/tiers_search_field.dart';

/// Recherche de client / fournisseur comme dans Sage : « abs » trouve
/// « Amadou B Sylla ».
void main() {
  bool trouve(String saisie, String nom, {String? tel}) =>
      rangTiers(saisie, nom: nom, telephone: tel) != null;

  test('initiales et débuts de mots collés', () {
    expect(trouve('abs', 'Amadou B Sylla'), isTrue);
    expect(trouve('ABS', 'Amadou B Sylla'), isTrue);
    expect(trouve('amab', 'Amadou B Sylla'), isTrue);
    expect(trouve('amsy', 'Amadou B Sylla'), isTrue);
    expect(trouve('as', 'Amadou B Sylla'), isTrue); // mot sauté
    expect(trouve('am sy', 'Amadou B Sylla'), isTrue);
    expect(trouve('sylla', 'Amadou B Sylla'), isTrue);
    expect(trouve('dou', 'Amadou B Sylla'), isTrue); // morceau de mot
  });

  test('accents et majuscules ignorés', () {
    expect(trouve('ets ke', 'Éts KÉITA & Frères'), isTrue);
    expect(trouve('ekf', 'Éts Kéita Frères'), isTrue);
  });

  test('ce qui ne correspond pas', () {
    expect(trouve('sba', 'Amadou B Sylla'), isFalse); // ordre inversé
    expect(trouve('xyz', 'Amadou B Sylla'), isFalse);
    expect(trouve('absz', 'Amadou B Sylla'), isFalse);
  });

  test('téléphone', () {
    expect(trouve('7612', 'Awa Diarra', tel: '+223 76 12 34 56'), isTrue);
    expect(trouve('99', 'Awa Diarra', tel: '76 99 00 00'), isFalse); // < 3
  });

  group('champ de saisie', () {
    const clients = [
      TiersOption(id: 1, nom: 'Boubacar Sangaré', telephone: '76 00 00 01'),
      TiersOption(id: 2, nom: 'Amadou B Sylla', telephone: '76 00 00 02'),
      TiersOption(id: 3, nom: 'Moussa Traoré'),
    ];

    Future<List<TiersOption?>> ouvrir(WidgetTester tester) async {
      final choix = <TiersOption?>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: TiersSearchField(
              label: 'Client',
              libelleAucun: 'Vente comptoir',
              selectedId: null,
              options: clients,
              onChanged: choix.add,
            ),
          ),
        ),
      ));
      return choix;
    }

    testWidgets('« abs » puis clic sur Amadou B Sylla', (tester) async {
      final choix = await ouvrir(tester);
      await tester.tap(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'abs');
      await tester.pumpAndSettle();
      expect(find.text('Amadou B Sylla'), findsOneWidget);
      expect(find.text('Boubacar Sangaré'), findsNothing);
      expect(find.text('Moussa Traoré'), findsNothing);

      await tester.tap(find.text('Amadou B Sylla'));
      await tester.pumpAndSettle();
      expect(choix.map((c) => c?.id), [2]);
    });

    testWidgets('« abs » puis Entrée', (tester) async {
      final choix = await ouvrir(tester);
      await tester.tap(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'abs');
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(choix.map((c) => c?.id), [2]);
    });

    testWidgets('champ vide : toute la liste avec Vente comptoir',
        (tester) async {
      await ouvrir(tester);
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(find.text('— Vente comptoir —'), findsOneWidget);
      expect(find.text('Moussa Traoré'), findsOneWidget);
    });
  });

  test('les plus pertinents d\'abord', () {
    const clients = [
      TiersOption(id: 1, nom: 'Boubacar Sangaré'),
      TiersOption(id: 2, nom: 'Amadou B Sylla'),
      TiersOption(id: 3, nom: 'Abs Distribution'),
      TiersOption(id: 4, nom: 'Moussa Traoré'),
    ];
    final noms =
        TiersSearchField.filtrer(clients, 'abs').map((c) => c.nom).toList();
    expect(noms, ['Abs Distribution', 'Amadou B Sylla']);
  });
}

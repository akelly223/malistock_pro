import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:malistock_pro/core/services/ticket_pdf_service.dart';
import 'package:malistock_pro/domain/entities/app_settings.dart';
import 'package:malistock_pro/domain/entities/document_type.dart';
import 'package:malistock_pro/domain/entities/printable_document.dart';
import 'package:malistock_pro/presentation/commercial_documents/widgets/choix_type_impression_dialog.dart';
import 'package:malistock_pro/presentation/commercial_documents/widgets/format_impression_dialog.dart';
import 'package:pdf/pdf.dart';

PrintableDocument _facture(int nbLignes) => PrintableDocument(
      typeDocument: 'FACTURE',
      numero: 'FAC-2026-0042',
      dateCreation: DateTime(2026, 12, 20, 10, 30),
      tiersNom: 'Client comptoir',
      lignes: List.generate(
        nbLignes,
        (i) => PrintableDocumentLine(
          designation: 'L’article n° ${i + 1} au nom assez long — cœur 🙂',
          quantite: 2.5,
          prixUnitaire: 1250000,
          totalLigne: 3125000,
          remisePct: 5,
        ),
      ),
      sousTotal: 3125000.0 * nbLignes,
      remise: 1000,
      totalHtNet: 3124000.0 * nbLignes,
      totalTva: 562320,
      tvaGlobalePct: 18,
      totalFinal: 3686320,
      montantPaye: 1000000,
      statutPaiement: 'partiel',
    );

void main() {
  const mm = PdfPageFormat.mm;
  const settings = AppSettingsEntity.defaut;

  Future<({Uint8List octets, double hauteur, int pages})> generer(
    int lignes, [
    PdfPageFormat? papier,
  ]) =>
      TicketPdfService.generer(
          document: _facture(lignes), settings: settings, papier: papier);

  test('la longueur du ticket suit le nombre d\'articles', () async {
    final court = await generer(1);
    final long = await generer(60);

    expect(String.fromCharCodes(court.octets.take(5)), '%PDF-');
    expect(court.hauteur.isFinite, isTrue);
    // Toujours plus haut que large, sinon Windows imprime en paysage.
    expect(court.hauteur, greaterThanOrEqualTo(59.9 * mm));
    expect(long.hauteur, greaterThan(court.hauteur * 4));
    expect(long.pages, 1);
  });

  test('pilote à longueur imposée : le ticket continue sur d\'autres pages',
      () async {
    final ticket = await generer(60, const PdfPageFormat(58 * mm, 210 * mm));
    expect(ticket.hauteur, 210 * mm);
    expect(ticket.pages, greaterThan(1));
  });

  test('imprimante A4 choisie par erreur : ticket d\'une seule page', () async {
    final ticket = await generer(60, PdfPageFormat.a4);
    expect(ticket.pages, 1);
  });

  Future<T?> choisir<T>(
    WidgetTester tester,
    Future<T?> Function(BuildContext) ouvrir,
    Future<void> Function() action,
  ) async {
    T? resultat;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => resultat = await ouvrir(context),
          child: const Text('Ouvrir'),
        ),
      ),
    ));
    await tester.tap(find.text('Ouvrir'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await action();
    await tester.pumpAndSettle();
    return resultat;
  }

  testWidgets('vente : « Ticket de caisse » = facture au format ticket',
      (tester) async {
    const attendu =
        (type: DocumentType.facture, format: FormatImpression.ticket);
    expect(
      await choisir(tester, showChoixTypeImpressionDialog, () async {
        await tester.ensureVisible(find.text('Ticket de caisse'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ticket de caisse'));
      }),
      attendu,
    );
    expect(
      await choisir(tester, showChoixTypeImpressionDialog,
          () => tester.sendKeyEvent(LogicalKeyboardKey.digit5)),
      attendu,
    );
  });

  testWidgets('vente : Entrée reste la facture A4', (tester) async {
    expect(
      await choisir(tester, showChoixTypeImpressionDialog,
          () => tester.sendKeyEvent(LogicalKeyboardKey.enter)),
      (type: DocumentType.facture, format: FormatImpression.a4),
    );
  });

  testWidgets('facture existante : Entrée = A4, 2 = ticket', (tester) async {
    expect(
      await choisir(tester, showFormatImpressionDialog,
          () => tester.sendKeyEvent(LogicalKeyboardKey.enter)),
      FormatImpression.a4,
    );
    expect(
      await choisir(tester, showFormatImpressionDialog,
          () => tester.sendKeyEvent(LogicalKeyboardKey.digit2)),
      FormatImpression.ticket,
    );
  });
}

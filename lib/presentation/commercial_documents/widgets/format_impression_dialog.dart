import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/theme/app_colors.dart';
import '../../../core/services/pdf_document_service.dart';
import '../../../core/services/ticket_pdf_service.dart';
import '../../../domain/entities/app_settings.dart';
import '../../../domain/entities/printable_document.dart';

enum FormatImpression { a4, ticket }

/// Imprime [document] dans le [format] choisi.
Future<void> imprimerAuFormat(
  FormatImpression format, {
  required PrintableDocument document,
  required AppSettingsEntity settings,
}) =>
    switch (format) {
      FormatImpression.a4 => PdfDocumentService.printDocument(
          document: document, settings: settings),
      FormatImpression.ticket =>
        TicketPdfService.imprimer(document: document, settings: settings),
    };

/// Demande le format d'impression d'une facture existante. Retourne null si
/// l'utilisateur annule. Raccourcis : 1 ou Entrée = A4, 2 = ticket.
Future<FormatImpression?> showFormatImpressionDialog(BuildContext context) {
  return showDialog<FormatImpression>(
    context: context,
    builder: (ctx) {
      void choisir(FormatImpression f) => Navigator.of(ctx).pop(f);
      void a4() => choisir(FormatImpression.a4);
      void ticket() => choisir(FormatImpression.ticket);
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.digit1): a4,
          const SingleActivator(LogicalKeyboardKey.numpad1): a4,
          const SingleActivator(LogicalKeyboardKey.enter): a4,
          const SingleActivator(LogicalKeyboardKey.numpadEnter): a4,
          const SingleActivator(LogicalKeyboardKey.digit2): ticket,
          const SingleActivator(LogicalKeyboardKey.numpad2): ticket,
        },
        child: Focus(
          autofocus: true,
          child: AlertDialog(
            scrollable: true,
            title: const Text('Format d\'impression'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TuileImpression(
                    icone: Icons.description_outlined,
                    titre: 'Page A4',
                    sousTitre: 'Facture complète, imprimante normale',
                    raccourci: '1',
                    parDefaut: true,
                    onTap: a4,
                  ),
                  TuileImpression(
                    icone: Icons.receipt_outlined,
                    titre: 'Ticket de caisse',
                    sousTitre: 'Petite imprimante, rouleau 57 mm (57×40)',
                    raccourci: '2',
                    onTap: ticket,
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Annuler'),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Choix cliquable des dialogues d'impression.
class TuileImpression extends StatelessWidget {
  final IconData icone;
  final String titre;
  final String sousTitre;
  final String raccourci;
  final bool parDefaut;
  final VoidCallback onTap;

  const TuileImpression({
    super.key,
    required this.icone,
    required this.titre,
    required this.sousTitre,
    required this.raccourci,
    this.parDefaut = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Material(
        color: parDefaut
            ? AppColors.primary.withValues(alpha: 0.08)
            : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: parDefaut ? AppColors.primary : AppColors.border,
          ),
        ),
        child: ListTile(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          leading: Icon(icone, color: AppColors.primary),
          title: Text(
            titre,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(sousTitre),
          trailing: Text(
            parDefaut ? '$raccourci / Entrée' : raccourci,
            style: const TextStyle(color: AppColors.textSecondary),
          ),
          onTap: onTap,
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/permissions/permissions.dart';
import '../../../domain/entities/document_type.dart';
import 'format_impression_dialog.dart';

/// Type sous lequel enregistrer la vente, et papier sur lequel l'imprimer.
typedef ChoixImpression = ({DocumentType type, FormatImpression format});

/// Types proposés par « Imprimer… » sur l'écran de vente, dans l'ordre de
/// la chaîne commerciale (comme dans Sage). Raccourcis clavier 1 à 4,
/// le numéro suivant étant le ticket de caisse.
/// Un poste vendeur ne fait que des proformas et des factures.
List<DocumentType> get typesImpressionVente => [
      DocumentType.proforma,
      if (!Permissions.posteVendeur) ...[
        DocumentType.bonCommande,
        DocumentType.bonLivraison,
      ],
      DocumentType.facture,
    ];

IconData _icone(DocumentType type) => switch (type) {
      DocumentType.proforma => Icons.request_quote_outlined,
      DocumentType.bonCommande => Icons.assignment_outlined,
      DocumentType.bonLivraison => Icons.local_shipping_outlined,
      _ => Icons.receipt_long_outlined,
    };

String _effet(DocumentType type) => switch (type) {
      DocumentType.proforma => 'Aucun effet sur le stock ni la caisse',
      DocumentType.bonCommande => 'Aucun effet sur le stock ni la caisse',
      DocumentType.bonLivraison => 'Le stock sort — pas de paiement enregistré',
      _ => 'Vente : le stock sort et le paiement est enregistré',
    };

/// Demande sous quel type enregistrer et imprimer la vente en cours.
/// Retourne null si l'utilisateur annule. Entrée = Facture A4. Le ticket de
/// caisse est une facture comme une autre, imprimée sur petit rouleau.
Future<ChoixImpression?> showChoixTypeImpressionDialog(BuildContext context) {
  return showDialog<ChoixImpression>(
    context: context,
    builder: (ctx) {
      void choisir(DocumentType t) =>
          Navigator.of(ctx).pop((type: t, format: FormatImpression.a4));
      void choisirTicket() => Navigator.of(ctx)
          .pop((type: DocumentType.facture, format: FormatImpression.ticket));
      final indexTicket = typesImpressionVente.length;
      return CallbackShortcuts(
        bindings: {
          for (var i = 0; i < typesImpressionVente.length; i++) ...{
            SingleActivator(
                    LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i)):
                () => choisir(typesImpressionVente[i]),
            SingleActivator(
                    LogicalKeyboardKey(LogicalKeyboardKey.numpad1.keyId + i)):
                () => choisir(typesImpressionVente[i]),
          },
          SingleActivator(LogicalKeyboardKey(
              LogicalKeyboardKey.digit1.keyId + indexTicket)): choisirTicket,
          SingleActivator(LogicalKeyboardKey(
              LogicalKeyboardKey.numpad1.keyId + indexTicket)): choisirTicket,
          const SingleActivator(LogicalKeyboardKey.enter): () =>
              choisir(DocumentType.facture),
          const SingleActivator(LogicalKeyboardKey.numpadEnter): () =>
              choisir(DocumentType.facture),
        },
        child: Focus(
          autofocus: true,
          child: AlertDialog(
            scrollable: true,
            title: const Text('Imprimer la vente comme…'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < typesImpressionVente.length; i++)
                    TuileImpression(
                      raccourci: '${i + 1}',
                      icone: _icone(typesImpressionVente[i]),
                      titre: typesImpressionVente[i].libelle,
                      sousTitre: _effet(typesImpressionVente[i]),
                      parDefaut:
                          typesImpressionVente[i] == DocumentType.facture,
                      onTap: () => choisir(typesImpressionVente[i]),
                    ),
                  TuileImpression(
                    icone: Icons.receipt_outlined,
                    titre: 'Ticket de caisse',
                    sousTitre: 'Facture sur petite imprimante, '
                        'rouleau 57 mm (57×40)',
                    raccourci: '${indexTicket + 1}',
                    onTap: choisirTicket,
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

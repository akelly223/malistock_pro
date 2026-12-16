import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/theme/app_colors.dart';
import '../../../core/permissions/permissions.dart';
import '../../../domain/entities/document_type.dart';

/// Types proposés par « Imprimer… » sur l'écran de vente, dans l'ordre de
/// la chaîne commerciale (comme dans Sage). Raccourcis clavier 1 à 4.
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
/// Retourne null si l'utilisateur annule. Entrée = Facture.
Future<DocumentType?> showChoixTypeImpressionDialog(BuildContext context) {
  return showDialog<DocumentType>(
    context: context,
    builder: (ctx) {
      void choisir(DocumentType t) => Navigator.of(ctx).pop(t);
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
          const SingleActivator(LogicalKeyboardKey.enter): () =>
              choisir(DocumentType.facture),
          const SingleActivator(LogicalKeyboardKey.numpadEnter): () =>
              choisir(DocumentType.facture),
        },
        child: Focus(
          autofocus: true,
          child: AlertDialog(
            title: const Text('Imprimer la vente comme…'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < typesImpressionVente.length; i++)
                    _TuileType(
                      raccourci: '${i + 1}',
                      type: typesImpressionVente[i],
                      parDefaut:
                          typesImpressionVente[i] == DocumentType.facture,
                      onTap: () => choisir(typesImpressionVente[i]),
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

class _TuileType extends StatelessWidget {
  final String raccourci;
  final DocumentType type;
  final bool parDefaut;
  final VoidCallback onTap;

  const _TuileType({
    required this.raccourci,
    required this.type,
    required this.parDefaut,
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
          leading: Icon(_icone(type), color: AppColors.primary),
          title: Text(
            type.libelle,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(_effet(type)),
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

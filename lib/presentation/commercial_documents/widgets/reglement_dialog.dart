import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_text_styles.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/document_payment_panel.dart'
    show documentPaymentModes;

/// Montant reçu et mode de paiement saisis dans [showReglementDialog].
class ReglementSaisi {
  final double montant;
  final String mode;
  const ReglementSaisi({required this.montant, required this.mode});
}

/// Règlement d'une facture depuis l'écran de saisie (comme le bouton
/// « Règlement » de Sage). Le montant reçu est pré-rempli avec le reste à
/// payer ; s'il le dépasse, la monnaie à rendre s'affiche.
Future<ReglementSaisi?> showReglementDialog(
  BuildContext context, {
  required double reste,
}) {
  return showDialog<ReglementSaisi>(
    context: context,
    builder: (_) => _ReglementDialog(reste: reste),
  );
}

class _ReglementDialog extends StatefulWidget {
  final double reste;
  const _ReglementDialog({required this.reste});

  @override
  State<_ReglementDialog> createState() => _ReglementDialogState();
}

class _ReglementDialogState extends State<_ReglementDialog> {
  late final _montantCtrl =
      TextEditingController(text: widget.reste.toStringAsFixed(0));
  String _mode = 'especes';

  /// Modes proposés : un avoir s'impute depuis la fiche de la facture.
  static final _modes =
      documentPaymentModes.where((m) => m.$1 != 'avoir').toList();

  @override
  void dispose() {
    _montantCtrl.dispose();
    super.dispose();
  }

  double get _montant =>
      double.tryParse(_montantCtrl.text.replaceAll(' ', '')) ?? 0;

  void _valider() {
    if (_montant <= 0) return;
    Navigator.of(context).pop(ReglementSaisi(montant: _montant, mode: _mode));
  }

  @override
  Widget build(BuildContext context) {
    final aRendre = _montant - widget.reste;
    final resteApres = widget.reste - _montant;
    return AlertDialog(
      title: const Text('Règlement'),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Reste à payer : ${CurrencyFormatter.format(widget.reste)}',
                style: AppTextStyles.bodyBold),
            const SizedBox(height: 14),
            TextField(
              controller: _montantCtrl,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
              ],
              decoration: const InputDecoration(
                labelText: 'Montant reçu (FCFA)',
                isDense: true,
              ),
              onTap: () => _montantCtrl.selection = TextSelection(
                  baseOffset: 0, extentOffset: _montantCtrl.text.length),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _valider(),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _mode,
              isDense: true,
              decoration: const InputDecoration(
                  labelText: 'Mode de paiement', isDense: true),
              items: [
                for (final m in _modes)
                  DropdownMenuItem(value: m.$1, child: Text(m.$2)),
              ],
              onChanged: (v) => setState(() => _mode = v ?? _mode),
            ),
            if (aRendre > 0.01) ...[
              const SizedBox(height: 12),
              Text('À rendre au client : ${CurrencyFormatter.format(aRendre)}',
                  style: AppTextStyles.bodyBold
                      .copyWith(color: AppColors.warning)),
            ] else if (resteApres > 0.01 && _montant > 0) ...[
              const SizedBox(height: 12),
              Text('Restera à payer : ${CurrencyFormatter.format(resteApres)}',
                  style: AppTextStyles.caption),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Annuler'),
        ),
        AppButton(
          label: 'Valider le règlement',
          onPressed: _montant > 0 ? _valider : null,
        ),
      ],
    );
  }
}

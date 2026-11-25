import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../app/theme/app_colors.dart';

/// Désignation d'une ligne de document, modifiable en texte libre
/// (comportement Sage Gestion).
///
/// Ex : article générique « X » en stock ; à la vente on clique sur le
/// nom et on tape « X1-5Z ». Ce libellé est imprimé sur la facture,
/// mais la ligne reste rattachée à l'article X : c'est son stock qui
/// diminue. Le nom de l'article dans le catalogue ne change pas.
///
/// Entrée ou clic ailleurs : valide. Échap : annule. Texte vide : on
/// garde le nom actuel.
class DesignationEditable extends StatefulWidget {
  final String nom;
  final TextStyle? style;

  /// Null : simple texte non modifiable (lecture seule).
  final ValueChanged<String>? onChanged;

  const DesignationEditable({
    super.key,
    required this.nom,
    required this.onChanged,
    this.style,
  });

  @override
  State<DesignationEditable> createState() => _DesignationEditableState();
}

class _DesignationEditableState extends State<DesignationEditable> {
  bool _enEdition = false;
  final _controller = TextEditingController();
  final _focusNode = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _commencer() {
    _controller.text = widget.nom;
    // Curseur en fin de texte : on corrige directement le libellé.
    _controller.selection =
        TextSelection.collapsed(offset: _controller.text.length);
    setState(() => _enEdition = true);
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _focusNode.requestFocus());
  }

  void _valider() {
    if (!_enEdition) return;
    final texte = _controller.text.trim();
    setState(() => _enEdition = false);
    if (texte.isNotEmpty && texte != widget.nom) {
      widget.onChanged?.call(texte);
    }
  }

  void _annuler() => setState(() => _enEdition = false);

  @override
  Widget build(BuildContext context) {
    if (widget.onChanged == null) return Text(widget.nom, style: widget.style);

    if (_enEdition) {
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _annuler,
        },
        child: TextField(
          controller: _controller,
          focusNode: _focusNode,
          maxLength: 150,
          style: widget.style,
          decoration: const InputDecoration(
            isDense: true,
            counterText: '',
            contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            helperText: 'Nom imprimé sur la facture (le stock ne change pas)',
          ),
          onSubmitted: (_) => _valider(),
          onTapOutside: (_) => _valider(),
        ),
      );
    }

    return Tooltip(
      message: 'Cliquer pour modifier le nom imprimé',
      waitDuration: const Duration(milliseconds: 600),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: _commencer,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: Row(
            children: [
              Flexible(child: Text(widget.nom, style: widget.style)),
              const SizedBox(width: 6),
              const Icon(Icons.edit_outlined,
                  size: 14, color: AppColors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}

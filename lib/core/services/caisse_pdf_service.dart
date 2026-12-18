import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../domain/entities/caisse.dart';
import '../constants/app_identity.dart';
import '../utils/currency_formatter.dart';
import '../utils/date_formatter.dart';

/// Rapport de caisse imprimable : une ou plusieurs caisses, avec leurs
/// totaux par mode de paiement, leur écart et le détail des opérations.
abstract final class CaissePdfService {
  static const _vert = PdfColor.fromInt(0xFF1E6F46);
  static const _rouge = PdfColor.fromInt(0xFFC23B33);
  static const _bordure = PdfColor.fromInt(0xFFBFC5CC);

  static Future<void> imprimer({
    required String nomEntreprise,
    required String titre,
    required List<CaisseSessionEntity> caisses,
  }) async {
    final octets = await compute(construire,
        (nomEntreprise: nomEntreprise, titre: titre, caisses: caisses));
    await Printing.layoutPdf(onLayout: (_) async => octets, name: titre);
  }

  static Future<Uint8List> construire(
      ({
        String nomEntreprise,
        String titre,
        List<CaisseSessionEntity> caisses,
      }) r) {
    final pdf = pw.Document();
    pdf.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      footer: (c) => pw.Text(
          'Page ${c.pageNumber}/${c.pagesCount} - MaliStock Pro '
          '${AppIdentity.version}',
          style: const pw.TextStyle(fontSize: 8)),
      build: (_) => [
        pw.Text(r.nomEntreprise,
            style: pw.TextStyle(
                fontSize: 18, fontWeight: pw.FontWeight.bold, color: _vert)),
        pw.Text(r.titre, style: const pw.TextStyle(fontSize: 12)),
        for (final c in r.caisses) ..._caisse(c),
      ],
    ));
    return pdf.save();
  }

  static List<pw.Widget> _caisse(CaisseSessionEntity c) {
    final ecart = c.ecart;
    return [
      pw.SizedBox(height: 18),
      pw.Text(c.userNom,
          style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
      pw.Text(
          'Ouverte le ${DateFormatter.formatDateTime(c.dateOuverture)}'
          '${c.estOuverte ? ' - encore ouverte' : ' - clôturée le ${DateFormatter.formatDateTime(c.dateCloture!)}'}',
          style: const pw.TextStyle(fontSize: 9)),
      pw.SizedBox(height: 6),
      _ligne('Fond de caisse', c.fondInitial),
      for (final e in c.totauxParMode.entries)
        _ligne('Total ${libellesModesPaiement[e.key] ?? e.key}', e.value),
      _ligne('Espèces attendues dans la caisse', c.especesAttendues),
      if (c.especesComptees != null)
        _ligne('Espèces comptées', c.especesComptees!),
      if (ecart != null)
        _ligne('Écart', ecart,
            couleur: ecart.abs() < 0.5 ? _vert : _rouge, gras: true),
      if (c.note != null)
        pw.Text('Note : ${c.note}', style: const pw.TextStyle(fontSize: 9)),
      pw.SizedBox(height: 8),
      if (c.mouvements.isNotEmpty)
        pw.TableHelper.fromTextArray(
          border: pw.TableBorder.all(color: _bordure, width: 0.5),
          headerStyle:
              pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
          cellStyle: const pw.TextStyle(fontSize: 9),
          cellAlignments: {4: pw.Alignment.centerRight},
          headers: ['Heure', 'Opération', 'Détail', 'Mode', 'Montant'],
          data: [
            for (final m in c.mouvements.reversed)
              [
                DateFormatter.formatDateTime(m.date),
                m.type.libelle,
                m.documentNumero ?? m.libelle ?? '',
                libellesModesPaiement[m.modePaiement] ?? m.modePaiement,
                CurrencyFormatter.formatSansDevise(m.montant),
              ],
          ],
        ),
    ];
  }

  static pw.Widget _ligne(String libelle, double montant,
      {PdfColor? couleur, bool gras = false}) {
    final style = pw.TextStyle(
        fontSize: 10,
        color: couleur,
        fontWeight: gras ? pw.FontWeight.bold : null);
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(libelle, style: style),
          pw.Text(CurrencyFormatter.format(montant), style: style),
        ],
      ),
    );
  }
}

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../domain/entities/app_settings.dart';
import '../../domain/entities/printable_document.dart';
import '../constants/app_identity.dart';
import '../utils/currency_formatter.dart';
import '../utils/date_formatter.dart';

/// Ticket de caisse pour petite imprimante thermique.
///
/// Les rouleaux « 57×40 » font 57 mm de large et 40 mm de diamètre : la
/// largeur est fixe, la longueur du ticket suit le nombre d'articles. Tout
/// est en noir, sans aplat ni logo : ces imprimantes n'ont pas de couleur.
abstract final class TicketPdfService {
  static const double _mm = PdfPageFormat.mm;

  /// Rouleau de 57 mm, dont la tête d'impression ne couvre que 48 mm.
  static const PdfPageFormat rouleau57 = PdfPageFormat(
    57 * _mm,
    double.infinity,
    marginLeft: 4.5 * _mm,
    marginRight: 4.5 * _mm,
    marginTop: 2 * _mm,
    marginBottom: 4 * _mm,
  );

  /// Au-delà, l'imprimante choisie n'est pas une imprimante à tickets.
  static const double _largeurMaxRouleau = 90 * _mm;

  /// Le pilote Windows passe en paysage si la page est plus large que
  /// haute : un ticket très court garde donc au moins cette hauteur.
  static const double _hauteurMin = 60 * _mm;

  /// Ouvre la boîte d'impression système avec le ticket du document.
  static Future<void> imprimer({
    required PrintableDocument document,
    required AppSettingsEntity settings,
  }) async {
    final ticket = await generer(document: document, settings: settings);
    await Printing.layoutPdf(
      name: document.numero,
      format: rouleau57.copyWith(height: ticket.hauteur),
      onLayout: (papier) async => (await generer(
        document: document,
        settings: settings,
        papier: papier,
      ))
          .octets,
    );
  }

  /// Construit le ticket. [papier] est le format annoncé par l'imprimante :
  /// le ticket s'adapte à sa largeur utile (57, 58 ou 80 mm) et se poursuit
  /// sur une autre page si le pilote impose une longueur trop courte.
  static Future<({Uint8List octets, double hauteur, int pages})> generer({
    required PrintableDocument document,
    required AppSettingsEntity settings,
    PdfPageFormat? papier,
  }) async {
    final format = _formatPour(papier);
    final contenu = _contenu(document, settings);

    final pdf = pw.Document();
    final page = pw.Page(
      pageFormat: format,
      build: (_) => pw.ConstrainedBox(
        constraints: pw.BoxConstraints(
          minHeight: _hauteurMin - format.marginTop - format.marginBottom,
        ),
        child: pw.Column(
          mainAxisSize: pw.MainAxisSize.min,
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: contenu,
        ),
      ),
    );
    pdf.addPage(page);
    final octets = await pdf.save();
    final hauteur = page.pageFormat.height;

    final estRouleau = papier != null && papier.width <= _largeurMaxRouleau;
    // 1 mm de tolérance : le pilote arrondit la longueur demandée.
    if (!estRouleau || hauteur <= papier.height + _mm) {
      return (octets: octets, hauteur: hauteur, pages: 1);
    }

    final pagine = pw.Document();
    pagine.addPage(pw.MultiPage(
      pageFormat: format.copyWith(height: papier.height),
      maxPages: 200,
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      build: (_) => _contenu(document, settings),
    ));
    return (
      octets: await pagine.save(),
      hauteur: papier.height,
      pages: pagine.document.pdfPageList.pages.length,
    );
  }

  static PdfPageFormat _formatPour(PdfPageFormat? papier) {
    if (papier == null || papier.width > _largeurMaxRouleau) return rouleau57;
    final utile = (papier.width > 70 * _mm ? 72 : 48) * _mm;
    final centrage = math.max(_mm, (papier.width - utile) / 2);
    return rouleau57.copyWith(
      width: papier.width,
      marginLeft: math.max(papier.marginLeft, centrage),
      marginRight: math.max(papier.marginRight, centrage),
    );
  }

  static List<pw.Widget> _contenu(
      PrintableDocument document, AppSettingsEntity settings) {
    final tva = document.totalTva ?? 0;
    return [
      _centre(settings.nomEntreprise.toUpperCase(), taille: 12, gras: true),
      if (_rempli(settings.slogan)) _centre(settings.slogan!),
      if (_rempli(settings.adresse)) _centre(settings.adresse!),
      if (_rempli(settings.telephone)) _centre('Tél : ${settings.telephone}'),
      if (_rempli(settings.nif)) _centre('NIF : ${settings.nif}'),
      if (_rempli(settings.rccm)) _centre('RCCM : ${settings.rccm}'),
      _separateur(),
      _texte('${document.typeDocument} ${document.numero}', gras: true),
      _texte('Date : ${DateFormatter.formatDateTime(document.dateCreation)}'),
      _texte('Client : ${document.tiersNom}'),
      if (_rempli(document.userNom)) _texte('Vendeur : ${document.userNom}'),
      _separateur(),
      for (final ligne in document.lignes) ...[
        _texte(ligne.designation, gras: true),
        _montant(_detail(ligne), ligne.totalHt ?? ligne.totalLigne),
        pw.SizedBox(height: 3),
      ],
      _separateur(),
      if (document.remise > 0) ...[
        _montant('Sous-total', document.sousTotal),
        _montant('Remise', -document.remise),
      ],
      if (tva > 0) ...[
        _montant('Total HT', document.totalHtNet ?? document.totalFinal - tva),
        _montant(_libelleTva(document.tvaGlobalePct), tva),
      ],
      _montant(tva > 0 ? 'TOTAL TTC' : 'TOTAL', document.totalFinal,
          taille: 9.5, gras: true, devise: true),
      if (document.resteAPayer > 0) ...[
        _montant('Payé', document.montantPaye),
        _montant('Reste à payer', document.resteAPayer, gras: true),
      ],
      _separateur(),
      _centre(settings.commentairePiedDePage),
      pw.SizedBox(height: 4),
      _centre('${AppIdentity.nomApp} - ${AppIdentity.editeur}', taille: 6),
    ];
  }

  static bool _rempli(String? s) => s != null && s.trim().isNotEmpty;

  static String _nombre(double n) =>
      n % 1 == 0 ? n.toStringAsFixed(0) : n.toString();

  static String _libelleTva(double? taux) =>
      taux == null ? 'TVA' : 'TVA (${_nombre(taux)} %)';

  static String _detail(PrintableDocumentLine ligne) {
    final quantite = CurrencyFormatter.formatSansDevise(ligne.quantite);
    final prix = CurrencyFormatter.formatSansDevise(ligne.prixUnitaire);
    final remise = ligne.remisePct ?? 0;
    return '$quantite x $prix${remise > 0 ? ' (-${_nombre(remise)}%)' : ''}';
  }

  /// Les polices PDF intégrées se limitent au Latin-1 : on remplace les
  /// espaces insécables et la typographie qui n'y figurent pas.
  static String _latin1(String s) => s
      .replaceAll(RegExp('[\u00A0\u202F\u2009]'), ' ')
      .replaceAll(RegExp('[\u2018\u2019]'), "'")
      .replaceAll(RegExp('[\u201C\u201D]'), '"')
      .replaceAll(RegExp('[\u2013\u2014]'), '-')
      .replaceAll('\u2026', '...')
      .replaceAll('\u0153', 'oe')
      .replaceAll('\u0152', 'OE')
      .replaceAll(RegExp('[^\u0000-\u00FF]', unicode: true), '?');

  static pw.TextStyle _style(double taille, bool gras) => pw.TextStyle(
        fontSize: taille,
        fontWeight: gras ? pw.FontWeight.bold : pw.FontWeight.normal,
      );

  static pw.Widget _texte(String texte, {bool gras = false}) =>
      pw.Text(_latin1(texte), style: _style(8, gras));

  static pw.Widget _centre(String texte,
          {double taille = 8, bool gras = false}) =>
      pw.Text(_latin1(texte),
          textAlign: pw.TextAlign.center, style: _style(taille, gras));

  static pw.Widget _montant(String libelle, double valeur,
      {double taille = 8, bool gras = false, bool devise = false}) {
    final montant = devise
        ? CurrencyFormatter.format(valeur)
        : CurrencyFormatter.formatSansDevise(valeur);
    return pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.end,
      children: [
        pw.Expanded(
            child: pw.Text(_latin1(libelle), style: _style(taille, gras))),
        pw.SizedBox(width: 4),
        pw.Text(_latin1(montant), style: _style(taille, gras)),
      ],
    );
  }

  static pw.Widget _separateur() => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 4),
        child: pw.Divider(
          height: 1,
          thickness: 0.7,
          borderStyle: pw.BorderStyle.dashed,
        ),
      );
}

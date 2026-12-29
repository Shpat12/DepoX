import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'dates.dart';
import 'json.dart';
import 'money.dart';
import 'print.dart';

/// Letrat A4 të bizneseve. Përmbajtja vjen e ngrirë nga serveri (`invoices.doc`), prandaj e njëjta faturë del gjithmonë njësoj.
/// Çka duhet të ketë secila: docs/FATURA-TATIMORE.md.
const _green = PdfColor.fromInt(0xff0d4f40), _soft = PdfColor.fromInt(0xffeef3f1), _muted = PdfColor.fromInt(0xff5b6964), _line = PdfColor.fromInt(0xffd6ddda);
const kNotFiscal = 'KUPON JO FISKAL';

String _sum(double v) => money(v).replaceAll(' €', '');

/// Çmimi pa TVSH ka katër shifra pas presjes: me dy, shuma nuk do të dilte.
String unitPrice(double v) {
  final s = v.toStringAsFixed(4).split('.'), whole = _sum(double.parse(s[0]));
  return '${whole.substring(0, whole.length - 3)},${s[1]}';
}

String docTitle(J d) => switch (d.s('kind')) { 'credit' => 'FATURË KORRIGJUESE, NOTË KREDITI', 'proforma' => 'PROFATURË', _ => d.b('vatRegistered') ? 'FATURË TATIMORE' : 'FATURË' };
String docFile(J d) => '${switch (d.s('kind')) { 'credit' => 'Nota-e-kreditit', 'proforma' => 'Profatura', _ => 'Fatura' }}-${d.s('number')}.pdf';

const _pays = {'cash': 'cash', 'card': 'kartelë', 'credit': 'transfer në bankë'};
String docPayment(J d) => [
      for (final p in d.l('payments')) p.s('method') == 'credit' && d.has('due') ? '${_pays['credit']}, deri më ${fmtDate(d.s('due'))}' : _pays[p.s('method')] ?? p.s('method'),
    ].join(' + ');

extension BusinessPapers on PrintService {
  pw.Widget _party(String title, J p) => pw.Expanded(
      child: pw.Container(
          padding: const pw.EdgeInsets.all(10), decoration: pw.BoxDecoration(border: pw.Border.all(color: _line, width: .8), borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4))),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(title, style: pw.TextStyle(fontSize: 8, color: _green, fontWeight: pw.FontWeight.bold)), pw.SizedBox(height: 3),
            pw.Text(p.s('name'), style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            for (final t in [if (p.has('address')) p.s('address'), if (p.has('taxNumber')) 'NUI / Nr. fiskal: ${p.s('taxNumber')}', if (p.has('vatNumber')) 'Nr. i TVSH-së: ${p.s('vatNumber')}']) pw.Padding(padding: const pw.EdgeInsets.only(top: 2.5), child: pw.Text(t)),
          ])));

  pw.Widget _head(String title, String number, J seller, String business, {String? under}) {
    final l = logo(business);
    return pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        if (l != null) pw.ConstrainedBox(constraints: const pw.BoxConstraints(maxWidth: 130, maxHeight: 56), child: pw.Image(pw.MemoryImage(l)))
        else pw.Text(seller.sn('brand') ?? seller.s('name'), style: pw.TextStyle(fontSize: 15, color: _green, fontWeight: pw.FontWeight.bold)),
        if (seller.has('phone')) pw.Padding(padding: const pw.EdgeInsets.only(top: 3), child: pw.Text('Tel. ${seller.s('phone')}', style: const pw.TextStyle(color: _muted))),
      ])),
      pw.SizedBox(width: 12),
      pw.SizedBox(width: 270, child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
        pw.Text(title, textAlign: pw.TextAlign.right, style: pw.TextStyle(fontSize: title.length > 20 ? 14 : 19, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 2), pw.Text('Nr. $number', style: pw.TextStyle(fontSize: 11.5, fontWeight: pw.FontWeight.bold)),
        if (under != null) pw.Padding(padding: const pw.EdgeInsets.only(top: 2), child: pw.Text(under, style: const pw.TextStyle(color: _muted))),
      ])),
    ]);
  }

  pw.Widget _strip(List<(String, String)> l) => pw.Container(
      width: double.infinity, padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 7), decoration: const pw.BoxDecoration(color: _soft, borderRadius: pw.BorderRadius.all(pw.Radius.circular(4))),
      child: pw.Wrap(spacing: 18, runSpacing: 4, children: [for (final (a, b) in l) pw.RichText(text: pw.TextSpan(text: '$a: ', children: [pw.TextSpan(text: b, style: pw.TextStyle(fontWeight: pw.FontWeight.bold))]))]));

  pw.Widget _signs(String a, String b) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 46),
      child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        for (final t in [a, b]) pw.Container(width: 180, padding: const pw.EdgeInsets.only(top: 4), decoration: const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(color: _muted, width: .7))), child: pw.Text(t, textAlign: pw.TextAlign.center, style: const pw.TextStyle(color: _muted))),
      ]));

  pw.Widget _table(List<String> head, List<List<String>> rows, Map<int, pw.TableColumnWidth> widths, {int left = 2}) => pw.TableHelper.fromTextArray(
      headers: head, data: rows, columnWidths: widths, border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: _line, width: .5), bottom: pw.BorderSide(color: _line, width: .5)),
      headerStyle: pw.TextStyle(fontSize: 8, color: PdfColors.white, fontWeight: pw.FontWeight.bold), headerDecoration: const pw.BoxDecoration(color: _green), cellStyle: const pw.TextStyle(fontSize: 8.6),
      cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4.5), headerAlignment: pw.Alignment.centerRight, cellAlignment: pw.Alignment.centerRight,
      headerAlignments: {for (var i = 0; i < left; i++) i: pw.Alignment.centerLeft}, cellAlignments: {for (var i = 0; i < left; i++) i: pw.Alignment.centerLeft});

  Future<Uint8List> _a4(List<pw.Widget> body, String foot, {String? stamp}) async {
    final doc = pw.Document(theme: await fonts(), title: foot);
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4, margin: const pw.EdgeInsets.fromLTRB(36, 34, 36, 26), maxPages: 500,
      footer: (c) => pw.Column(children: [
        if (stamp != null) pw.Padding(padding: const pw.EdgeInsets.only(top: 8, bottom: 4), child: pw.Text(stamp, style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, letterSpacing: .6))),
        pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [for (final t in [foot, 'Faqja ${c.pageNumber} nga ${c.pagesCount}']) pw.Text(t, style: const pw.TextStyle(fontSize: 7.5, color: _muted))]),
      ]),
      build: (_) => [pw.DefaultTextStyle.merge(style: const pw.TextStyle(fontSize: 9.2), child: body.first), ...body.skip(1)],
    ));
    return doc.save();
  }

  /// Fatura tatimore, nota e kreditit ose profatura.
  Future<Uint8List> docPdf(J d, String business) {
    final vat = d.b('vatRegistered'), seller = d.j('seller'), proforma = d.s('kind') == 'proforma', credit = d.s('kind') == 'credit', lines = d.l('lines'), byDay = lines.any((l) => l.has('delivery')), off = lines.any((l) => l.n('discount') != 0);
    const small = pw.TextStyle(fontSize: 9.2);
    pw.Widget sum(String a, String b, {bool big = false}) => pw.Container(
        padding: pw.EdgeInsets.symmetric(vertical: big ? 6 : 2.5), decoration: big ? const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(color: _green, width: 1.4))) : null,
        child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [for (final t in [a, b]) pw.Text(t, style: pw.TextStyle(fontSize: big ? 13 : 9.2, fontWeight: big ? pw.FontWeight.bold : null))]));
    var n = 0;
    return _a4([
      pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        _head(docTitle(d), d.s('number'), seller, business, under: proforma ? 'Vlen deri më ${fmtDate(d.s('until'))}' : null),
        pw.SizedBox(height: 14),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [_party('SHITËSI', seller), pw.SizedBox(width: 10), _party('BLERËSI', d.j('buyer'))]),
        pw.SizedBox(height: 10),
        _strip([
          ('Data e lëshimit', fmtDate(d.s('issued'))),
          if (d.has('from')) ('Malli i dhënë', '${fmtDate(d.s('from'))} deri ${fmtDate(d.s('supplied'))}') else if (credit) ('Data e kthimit', fmtDate(d.s('supplied'))) else if (d.has('supplied')) ('Data e furnizimit', fmtDate(d.s('supplied'))),
          if (credit) ('Korrigjon faturën', '${d.j('reference').s('number')}, ${fmtDate(d.j('reference').s('issued'))}'),
          if (credit) ('Arsyeja', d.s('reason')),
          if (!credit && !proforma) ('Pagesa', docPayment(d)),
        ]),
        pw.SizedBox(height: 12),
      ]),
      _table(
        ['Nr.', 'Përshkrimi', if (byDay) 'Fletëdërgesa', 'Sasia', if (vat) 'Çmimi pa TVSH' else 'Çmimi', if (off) 'Zbritja', if (vat) ...['Vlera pa TVSH', 'TVSH %', 'TVSH', 'Me TVSH'] else 'Vlera'],
        [
          for (final l in lines)
            [
              '${++n}', l.s('name'), if (byDay) '${l.s('delivery')}\n${fmtDate(l.sn('day'))}', '${qty(l.n('qty'))} ${l.s('unit')}', unitPrice(l.n('price')), if (off) l.n('discount') == 0 ? '—' : _sum(l.n('discount')),
              if (vat) ...[_sum(l.n('net')), qty(l.n('vatRate')), _sum(l.n('vat'))], _sum(l.n('total')),
            ],
        ],
        {0: const pw.FixedColumnWidth(24), 1: const pw.FlexColumnWidth(3), if (byDay) 2: const pw.FixedColumnWidth(74)}, left: byDay ? 3 : 2,
      ),
      pw.SizedBox(height: 12),
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          if (seller.has('bankAccount')) pw.Text('${seller.sn('bankName') ?? 'Banka'}, llogaria ${seller.s('bankAccount')}', style: small),
          if (!vat) pw.Text('Shitësi nuk është i regjistruar për TVSH.', style: small),
          if (d.has('exempt')) pw.Text('TVSH 0%: ${d.s('exempt')}', style: small),
          if (proforma) pw.Text('Nuk është faturë tatimore. Fatura lëshohet kur blihet malli.', style: small),
        ])),
        pw.SizedBox(width: 20),
        pw.SizedBox(width: 230, child: pw.Column(children: [
          if (vat) ...[
            for (final r in d.l('rates')) ...[sum('Baza me TVSH ${qty(r.n('rate'))}%', _sum(r.n('net'))), if (r.n('rate') > 0) sum('TVSH ${qty(r.n('rate'))}%', _sum(r.n('vat')))],
            pw.Divider(height: 7, thickness: .5, color: _line), sum('Gjithsej pa TVSH', _sum(d.n('net'))), sum('TVSH gjithsej', _sum(d.n('vat'))), pw.SizedBox(height: 4),
          ],
          sum('TOTALI', money(d.n('total')), big: true),
        ])),
      ]),
      if (!proforma) _signs('Lëshoi: ${d.s('user')}', 'Pranoi'),
    ], '${docTitle(d) == 'FATURË KORRIGJUESE, NOTË KREDITI' ? 'Notë krediti' : proforma ? 'Profatura' : 'Fatura'} ${d.s('number')}', stamp: proforma ? kNotFiscal : null);
  }

  /// Fletëdërgesa: vetëm malli dhe sasia, me nënshkrimet. Pa printer A4 del te printeri i faturave.
  Future<Uint8List> deliveryPdf(J sale, J business, J buyer) {
    var n = 0;
    final seller = J({'name': business.sn('legalName') ?? business.s('name'), 'brand': business.s('name'), 'phone': business.sn('phone'), 'address': business.sn('address'), 'taxNumber': business.sn('taxNumber')});
    return _a4([
      pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        _head('FLETËDËRGESË', sale.s('deliveryNo'), seller, business.s('id'), under: fmtTime(sale.sn('soldAt'))), pw.SizedBox(height: 14),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [_party('DORËZON', seller), pw.SizedBox(width: 10), _party('PRANON', buyer)]), pw.SizedBox(height: 14),
      ]),
      _table(['Nr.', 'Malli', 'Sasia'], [for (final i in sale.l('items')) ['${++n}', i.s('name'), '${qty(i.n('qty'))} ${i.s('unit')}']], {0: const pw.FixedColumnWidth(24), 1: const pw.FlexColumnWidth(4), 2: const pw.FlexColumnWidth(1)}),
      pw.Padding(padding: const pw.EdgeInsets.only(top: 10), child: pw.Text(sale.s('doc') == 'monthly' ? 'Nuk është faturë. Fatura tatimore lëshohet për tërë muajin.' : 'Nuk është faturë.', style: const pw.TextStyle(fontSize: 9.2, color: _muted))),
      _signs('Dorëzoi', 'Pranoi'),
    ], 'Fletëdërgesa ${sale.s('deliveryNo')}', stamp: kNotFiscal);
  }

  List<PLine> deliveryLines(J sale, J business, J buyer) => [
        PLine.center(business.s('name'), big: true),
        const PLine.rule(),
        const PLine.center('FLETËDËRGESË', bold: true), PLine.center(sale.s('deliveryNo'), bold: true),
        PLine('Data', fmtTime(sale.sn('soldAt'))),
        PLine('Pranon', buyer.s('name')), if (buyer.has('taxNumber')) PLine('NUI', buyer.s('taxNumber')),
        const PLine.rule(),
        for (final i in sale.l('items')) PLine(i.s('name'), '${qty(i.n('qty'))} ${i.s('unit')}'),
        const PLine.rule(),
        const PLine.center('Nuk është faturë.', small: true), const PLine.center(kNotFiscal, bold: true),
        const PLine(' '), const PLine(' '), const PLine('Dorëzoi ____________'), const PLine(' '), const PLine(' '), const PLine('Pranoi _____________'),
      ];

  Future<void> printDoc(J d, String business) async => a4((_) => docPdf(d, business), docFile(d));
  Future<void> printDelivery(J sale, J business, J buyer) async => hasA4 ? await a4((_) => deliveryPdf(sale, business, buyer), 'Fletedergesa-${sale.s('deliveryNo')}.pdf') : await lines(deliveryLines(sale, business, buyer), 'Fletëdërgesa');
}

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:barcode/barcode.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'api.dart' show Fail;
import 'barcode.dart';
import 'dates.dart';
import 'json.dart';
import 'local.dart';
import 'money.dart';

const kMethods = {'cash': 'Cash', 'card': 'Kartelë', 'credit': 'Borxh', 'till': 'Nga arka', 'bank': 'Bankë'};

/// Një rresht kuponi; i njëjti dokument shkon te PDF dhe te printeri termik.
class PLine {
  const PLine(this.left, [this.right = '', this.big = false]) : qr = false, center = false, rule = false, bold = big;
  const PLine.center(this.left, {this.big = false}) : qr = false, right = '', center = true, rule = false, bold = big;
  const PLine.qr(this.left) : qr = true, right = '', big = false, center = true, rule = false, bold = false;
  const PLine.rule() : qr = false, left = '', right = '', big = false, center = false, rule = true, bold = false;
  final String left, right;
  final bool big, center, rule, bold, qr;
}

List<PLine> receiptLines(J r, J b, J? store) {
  // Si në server: mblidhen rreshtat e së njëjtës normë, pastaj rrumbullakohet një herë.
  final vat = <double, int>{};
  if (b.b('vatRegistered')) {
    for (final i in r.l('items')) {
      final v = i.n('vatRate');
      vat[v] = (vat[v] ?? 0) + cents(i.n('total'));
    }
  }
  final cash = r.l('payments').where((p) => p.s('method') == 'cash').fold(0.0, (a, p) => a + p.n('amount'));
  final change = r.has('tendered') ? r.n('tendered') - cash : 0.0;
  final fiscal = r.has('fiscal') ? r.j('fiscal') : r.l('coupons').where((c) => c.i('type') == 1).firstOrNull;
  String? pick(String k) => store?.sn(k) ?? b.sn(k);
  return [
    PLine.center(b.s('name'), big: true),
    if (store != null && store.s('name') != b.s('name')) PLine.center(store.s('name')),
    if (pick('address') case final a?) PLine.center(a),
    if (b.sn('taxNumber') case final t?) PLine.center('NUI: $t'),
    if (pick('phone') case final p?) PLine.center(p),
    const PLine.rule(),
    PLine(r.has('number') ? 'Nr. ${r.i('number')}' : 'Pa internet', fmtTime(r.s('soldAt'))),
    PLine('Arkëtari', r.sn('cashier') ?? r.s('userName')),
    if (r.sn('customer') case final c?) PLine('Klienti', c),
    const PLine.rule(),
    for (final i in r.l('items')) ...[
      PLine(i.s('name')),
      PLine('  ${qty(i.n('qty'))} ${i.s('unit')} x ${money(i.n('unitPrice'))}', money(i.n('total') + i.n('discount'))),
      if (i.n('discount') > 0) PLine('  Zbritje', '-${money(i.n('discount'))}'),
    ],
    const PLine.rule(),
    PLine('TOTALI', money(r.n('total')), true),
    for (final e in vat.entries)
      if (e.key > 0) PLine('Prej tyre TVSH ${qty(e.key)}%', money(euro(vatIn(e.value, e.key)))),
    for (final p in r.l('payments')) PLine(kMethods[p.s('method')] ?? '', money(p.n('amount'))),
    if (change > 0.004) ...[PLine('Dhënë', money(r.n('tendered'))), PLine('Kusuri', money(change))],
    const PLine.rule(),
    if (fiscal != null) ...[
      PLine.center(fiscal.s('mode') == 'live' ? 'KUPON FISKAL' : 'PROVË E KUPONIT FISKAL'),
      PLine('Nr. i kuponit', '${fiscal.i('no')}'),
      PLine('Nr. i verifikimit', fiscal.s('verificationNo')),
      PLine.qr(fiscal.s('qr')),
      const PLine.rule(),
    ],
    if (b.sn('receiptFooter') case final f?) PLine.center(f),
    if (fiscal?.s('mode') != 'live') const PLine.center('Ky dokument nuk është kupon fiskal'),
  ];
}

/// Shndërrimi në CP858, faqja e kodit që njohin printerët termikë për ë, ç dhe €.
Uint8List cp858(String s) {
  const map = {'ë': 0x89, 'Ë': 0xD3, 'ç': 0x87, 'Ç': 0x80, '€': 0xD5, '×': 0x9E, 'é': 0x82, 'è': 0x8A, 'à': 0x85, 'á': 0xA0, 'ä': 0x84, 'Ä': 0x8E, 'ö': 0x94, 'Ö': 0x99, 'ü': 0x81, 'Ü': 0x9A, 'í': 0xA1, 'ó': 0xA2, 'ú': 0xA3, 'ñ': 0xA4, 'ß': 0xE1, 'š': 0x73, 'ž': 0x7A, 'č': 0x63, 'ć': 0x63, 'đ': 0x64, 'Š': 0x53, 'Ž': 0x5A, 'Č': 0x43, 'Ć': 0x43, '–': 0x2D, '—': 0x2D, '’': 0x27, '«': 0xAE, '»': 0xAF};
  return Uint8List.fromList([
    for (final r in s.runes)
      if (r >= 32 && r < 127) r else map[String.fromCharCode(r)] ?? 0x3F,
  ]);
}

/// ESC/POS: [cols] është 48 për letër 80 mm dhe 32 për 58 mm.
Uint8List escPos(List<PLine> lines, {int cols = 48, bool drawer = false}) {
  final o = BytesBuilder()..add([0x1B, 0x40, 0x1B, 0x74, 19]);
  if (drawer) o.add([0x1B, 0x70, 0, 25, 250]);
  for (final l in lines) {
    if (l.rule) {
      o.add([...cp858('-' * cols), 10]);
      continue;
    }
    if (l.qr) {
      final data = ascii.encode(l.left), n = data.length + 3;
      o.add([
        0x1B, 0x61, 1, // në mes
        0x1D, 0x28, 0x6B, 4, 0, 0x31, 0x41, 50, 0, // modeli 2
        0x1D, 0x28, 0x6B, 3, 0, 0x31, 0x43, cols < 40 ? 4 : 5, // madhësia e pikës
        0x1D, 0x28, 0x6B, 3, 0, 0x31, 0x45, 48, // korrigjimi L
        0x1D, 0x28, 0x6B, n & 255, n >> 8, 0x31, 0x50, 48, ...data, //
        0x1D, 0x28, 0x6B, 3, 0, 0x31, 0x51, 48, 10,
      ]);
      continue;
    }
    final width = l.big ? cols ~/ 2 : cols;
    o.add([0x1B, 0x61, l.center ? 1 : 0, 0x1D, 0x21, l.big ? 0x11 : 0, 0x1B, 0x45, l.bold ? 1 : 0]);
    var left = l.left;
    // Teksti i gjatë thyhet; shuma qëndron gjithmonë e plotë në rreshtin e fundit, djathtas.
    final room = l.right.isEmpty ? width : width - l.right.length - 1;
    while (left.length > (room < 1 ? width : room)) {
      final cut = left.length < width ? left.length : width;
      final space = left.substring(0, cut).trimRight().lastIndexOf(' ');
      final at = space > width ~/ 2 ? space : cut;
      o.add([...cp858(left.substring(0, at)), 10]);
      left = left.substring(at).trimLeft();
    }
    o.add([...cp858(l.right.isEmpty ? left : left.padRight(width - l.right.length) + l.right), 10]);
  }
  // Largo letrën nga thika dhe prite.
  o.add([0x1D, 0x21, 0, 0x1B, 0x45, 0, 0x1B, 0x61, 0, 0x1B, 0x64, 4, 0x1D, 0x56, 66, 0]);
  return o.toBytes();
}

class PrintService {
  PrintService(this.local);
  final Local local;

  bool get network => local.get('printMode') == 'net';
  bool get narrow => local.get('paper') == '58';
  static bool get desktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  pw.ThemeData? _theme;
  Future<pw.ThemeData> _fonts() async => _theme ??= pw.ThemeData.withFont(
      base: pw.Font.ttf(await rootBundle.load('assets/fonts/Inter-Regular.ttf')), bold: pw.Font.ttf(await rootBundle.load('assets/fonts/Inter-Bold.ttf')));

  Future<Uint8List> linesPdf(List<PLine> lines) async {
    final w = (narrow ? 58 : 80) * PdfPageFormat.mm, size = narrow ? 7.5 : 9.0;
    final doc = pw.Document(theme: await _fonts());
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat(w, double.infinity, marginLeft: 4 * PdfPageFormat.mm, marginRight: 4 * PdfPageFormat.mm, marginTop: 3 * PdfPageFormat.mm, marginBottom: 6 * PdfPageFormat.mm),
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, mainAxisSize: pw.MainAxisSize.min, children: [
        for (final l in lines)
          if (l.qr)
            pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: 6), child: pw.Center(child: pw.BarcodeWidget(barcode: Barcode.qrCode(), data: l.left, width: (narrow ? 38 : 46) * PdfPageFormat.mm, height: (narrow ? 38 : 46) * PdfPageFormat.mm, drawText: false)))
          else if (l.rule)
            pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: 4), child: pw.Divider(height: 1, thickness: .6, borderStyle: pw.BorderStyle.dashed))
          else
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 1),
              child: pw.DefaultTextStyle.merge(
                style: pw.TextStyle(fontSize: l.big ? size * 1.45 : size, fontWeight: l.bold ? pw.FontWeight.bold : pw.FontWeight.normal),
                child: l.center
                    ? pw.Text(l.left, textAlign: pw.TextAlign.center)
                    : pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [pw.Expanded(child: pw.Text(l.left)), if (l.right.isNotEmpty) pw.Text(l.right)]),
              ),
            ),
      ]),
    ));
    return doc.save();
  }

  Future<void> receipt(J r, J business, J? store, {bool drawer = false}) => lines(receiptLines(r, business, store), 'Kupon', drawer: drawer);

  Future<void> lines(List<PLine> lines, String name, {bool drawer = false}) async {
    if (network) return _socket(escPos(lines, cols: narrow ? 32 : 48, drawer: drawer && local.flag('drawer')));
    await _pdf(await linesPdf(lines), name, 'printer');
  }

  Future<void> openDrawer() => _socket(Uint8List.fromList([0x1B, 0x40, 0x1B, 0x70, 0, 25, 250]));

  Future<void> _socket(Uint8List data) async {
    final address = (local.get('printerIp') ?? '').split(':');
    if (address.first.isEmpty) throw const Fail('Vendosni adresën e printerit te Cilësimet.');
    Socket? s;
    try {
      s = await Socket.connect(address.first, address.length > 1 ? int.tryParse(address[1]) ?? 9100 : 9100, timeout: const Duration(seconds: 4));
      s.add(data);
      await s.flush().timeout(const Duration(seconds: 6));
      await s.close().timeout(const Duration(seconds: 6));
    } catch (_) {
      throw const Fail('Printeri nuk u përgjigj. Kontrolloni nëse është i ndezur dhe në të njëjtin rrjet.');
    } finally {
      s?.destroy();
    }
  }

  /// Në kompjuter, me printer të zgjedhur, printon pa dritare; përndryshe hap dritaren e sistemit.
  Future<void> _pdf(Uint8List pdf, String name, String key) async {
    final url = local.get(key);
    if (desktop && url != null) {
      final p = (await Printing.listPrinters()).where((x) => x.url == url).firstOrNull;
      if (p == null) throw const Fail('Printeri i zgjedhur nuk u gjet. Zgjidheni përsëri te Cilësimet.');
      if (!await Printing.directPrintPdf(printer: p, onLayout: (_) => pdf, name: name, usePrinterSettings: true)) throw const Fail('Printimi nuk u krye.');
      return;
    }
    await Printing.layoutPdf(onLayout: (_) => pdf, name: name, dynamicLayout: false);
  }

  /// Etiketa rafti 60×40 mm me çmim dhe barkod.
  Future<Uint8List> labelsPdf(List<J> list) async {
    final doc = pw.Document(theme: await _fonts());
    const f = PdfPageFormat(60 * PdfPageFormat.mm, 40 * PdfPageFormat.mm, marginAll: 2.5 * PdfPageFormat.mm);
    for (final p in list) {
      final code = p.ss('barcodes').firstOrNull;
      final kind = code == null ? null : validEan13(code) ? Barcode.ean13() : RegExp(r'^[\x20-\x7e]+$').hasMatch(code) ? Barcode.code128() : null;
      doc.addPage(pw.Page(
        pageFormat: f,
        build: (_) => pw.Column(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          pw.Text(p.s('name'), maxLines: 2, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
          pw.Text(money(p.n('salePrice')), style: pw.TextStyle(fontSize: 19, fontWeight: pw.FontWeight.bold)),
          pw.Text('për ${p.s('unit')}', style: const pw.TextStyle(fontSize: 7)),
          if (kind != null) pw.BarcodeWidget(barcode: kind, data: code!, width: 46 * PdfPageFormat.mm, height: 11 * PdfPageFormat.mm, textStyle: const pw.TextStyle(fontSize: 7)),
        ]),
      ));
    }
    return doc.save();
  }

  Future<void> labels(List<J> list) async => _pdf(await labelsPdf(list), 'Etiketa', 'labelPrinter');
}

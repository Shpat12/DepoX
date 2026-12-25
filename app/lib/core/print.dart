import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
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
import 'logo.dart';
import 'money.dart';

const kMethods = {'cash': 'Cash', 'card': 'Kartelë', 'credit': 'Borxh', 'till': 'Nga arka', 'bank': 'Bankë'};

/// Reklama në fund të çdo fature.
const kAdvert = ('MarketetOS', 'Program për markete', 'Tel. 043 505 299');

enum PKind { text, rule, qr, logo, edges }

/// Një rresht fature; i njëjti dokument shkon te PDF dhe te printeri termik.
class PLine {
  const PLine(this.left, [this.right = '', this.big = false]) : kind = PKind.text, center = false, bold = big, small = false, logo = null;
  const PLine.bold(this.left, [this.right = '']) : kind = PKind.text, big = false, center = false, bold = true, small = false, logo = null;
  const PLine.center(this.left, {this.big = false, bool bold = false, this.small = false}) : kind = PKind.text, right = '', center = true, bold = big || bold, logo = null;
  const PLine.qr(this.left) : kind = PKind.qr, right = '', big = false, center = true, bold = false, small = false, logo = null;
  const PLine.rule() : kind = PKind.rule, left = '', right = '', big = false, center = false, bold = false, small = false, logo = null;
  const PLine.logo(Uint8List this.logo) : kind = PKind.logo, left = '', right = '', big = false, center = true, bold = false, small = false;

  /// Vija te të dy skajet, për provën e pozicionit.
  const PLine.edges() : kind = PKind.edges, left = '', right = '', big = false, center = false, bold = false, small = false, logo = null;
  final PKind kind;
  final String left, right;
  final bool big, center, bold, small;
  final Uint8List? logo;
}

List<PLine> receiptLines(J r, J b, J? store, {Uint8List? logo}) {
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
    if (logo != null) PLine.logo(logo),
    PLine.center(b.s('name'), big: true),
    if (store != null && store.s('name') != b.s('name')) PLine.center(store.s('name')),
    if (pick('address') case final a?) PLine.center(a),
    if (b.sn('taxNumber') case final t?) PLine.center('NUI: $t'),
    if (pick('phone') case final p?) PLine.center('Tel. $p'),
    const PLine.rule(),
    PLine(r.has('number') ? 'Nr. ${r.i('number')}' : 'Pa internet', fmtTime(r.s('soldAt'))),
    PLine('Arkëtari', r.sn('cashier') ?? r.s('userName')),
    if (r.sn('customer') case final c?) PLine('Klienti', c),
    const PLine.rule(),
    for (final i in r.l('items')) ...[
      PLine.bold(i.s('name')),
      PLine('${qty(i.n('qty'))} ${i.s('unit')} × ${money(i.n('unitPrice'))}', money(i.n('total') + i.n('discount'))),
      if (i.n('discount') > 0) PLine('Zbritje', '-${money(i.n('discount'))}'),
    ],
    const PLine.rule(),
    PLine('TOTALI', money(r.n('total')), true),
    for (final e in vat.entries)
      if (e.key > 0) PLine('Prej tyre TVSH ${qty(e.key)}%', money(euro(vatIn(e.value, e.key)))),
    for (final p in r.l('payments')) PLine(kMethods[p.s('method')] ?? '', money(p.n('amount'))),
    if (change > 0.004) ...[PLine('Dhënë', money(r.n('tendered'))), PLine.bold('Kusuri', money(change))],
    const PLine.rule(),
    if (fiscal != null) ...[
      PLine.center(fiscal.s('mode') == 'live' ? 'KUPON FISKAL' : 'PROVË E KUPONIT FISKAL'),
      PLine('Nr. i kuponit', '${fiscal.i('no')}'),
      PLine('Nr. i verifikimit', fiscal.s('verificationNo')),
      PLine.qr(fiscal.s('qr')),
      const PLine.rule(),
    ],
    if (b.sn('receiptFooter') case final f?) PLine.center(f),
    if (fiscal?.s('mode') != 'live') const PLine.center('Ky dokument nuk është kupon fiskal', small: true),
    const PLine.rule(),
    PLine.center(kAdvert.$1, bold: true),
    PLine.center(kAdvert.$2, small: true),
    PLine.center(kAdvert.$3, bold: true),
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
Uint8List escPos(List<PLine> lines, {int cols = 48, bool drawer = false, int shift = 0, bool tall = false}) {
  final o = BytesBuilder()..add([0x1B, 0x40, 0x1B, 0x74, 19]);
  if (drawer) o.add([0x1B, 0x70, 0, 25, 250]);
  // Printeri termik zhvendoset vetëm djathtas (8 pika për mm); majtas e kufizon vetë koka e tij.
  if (shift > 0) o.add([0x1D, 0x4C, shift * 8 & 255, shift * 8 >> 8]);
  final size = tall ? 0x01 : 0;
  for (final l in lines) {
    if (l.kind == PKind.logo) {
      o.add([0x1B, 0x61, 1, ...logoRaster(l.logo!, cols * 8), 10, 0x1B, 0x61, 0]);
      continue;
    }
    if (l.kind == PKind.edges) {
      o.add([0x1D, 0x21, 0, 0x1B, 0x61, 0, ...cp858('|${' ' * (cols - 2)}|'), 10]);
      continue;
    }
    if (l.kind == PKind.rule) {
      o.add([0x1D, 0x21, 0, 0x1B, 0x45, 0, ...cp858('-' * cols), 10]);
      continue;
    }
    if (l.kind == PKind.qr) {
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
    o.add([0x1B, 0x61, l.center ? 1 : 0, 0x1D, 0x21, l.big ? 0x11 : l.small ? 0 : size, 0x1B, 0x45, l.bold ? 1 : 0]);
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

/// Ku bie fatura në letër: gjerësia e fletës, skaji i majtë dhe gjerësia e tekstit, në pika PDF.
typedef Place = ({double page, double left, double width});

const _mm = PdfPageFormat.mm;

/// Printeri tregon vetë sa letër ka dhe ku mund të shkruajë. [paper]: 58, 80, ose null kur vendos printeri.
///
/// Fatura del gjithmonë brenda pjesës që printohet. Printeri i zakonshëm (A4) merr një shirit në të majtë.
Place placeOn(PdfPageFormat f, {int? paper, double shift = 0}) {
  final can = f.width - f.marginLeft - f.marginRight;
  final roll = f.width.isFinite && f.width > 30 * _mm && f.width < 110 * _mm && can > 30 * _mm;
  final want = (paper == 58 ? 48 : 72) * _mm;
  final double page, from, room;
  if (roll) {
    (page, from, room) = (f.width, f.marginLeft, can);
  } else {
    page = (paper == 58 ? 58 : 80) * _mm;
    (from, room) = ((page - want) / 2, want);
  }
  final width = min(paper == null && roll ? room : want, room) - 2 * _mm;
  final left = from + (room - width) / 2 + shift * _mm;
  return (page: page, left: max(0, min(left, page - width)), width: width);
}

class PrintService {
  PrintService(this.local);
  final Local local;

  bool get network => local.get('printMode') == 'net';

  /// null = sipas printerit; te printeri në rrjet duhet zgjedhur, sepse ai nuk e tregon.
  int? get paper => int.tryParse(local.get('paper') ?? '');
  bool get narrow => paper == 58;
  int get shift => int.tryParse(local.get('paperShift') ?? '') ?? 0;
  double get scale => const {'s': .88, 'l': 1.16}[local.get('paperText')] ?? 1;
  static bool get desktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  /// Logoja e marketit, e ruajtur në pajisje që të dalë edhe pa server.
  Uint8List? logo(String business) {
    final j = local.json('logo:$business');
    if (j is! Map || j['png'] is! String) return null;
    return base64Decode(j['png'] as String);
  }

  pw.ThemeData? _theme;
  Future<pw.ThemeData> _fonts() async => _theme ??= pw.ThemeData.withFont(
      base: pw.Font.ttf(await rootBundle.load('assets/fonts/Inter-Regular.ttf')), bold: pw.Font.ttf(await rootBundle.load('assets/fonts/Inter-Bold.ttf')));

  Future<Uint8List> linesPdf(List<PLine> lines, [PdfPageFormat format = PdfPageFormat.a4]) async {
    final at = placeOn(format, paper: paper, shift: shift.toDouble()), w = at.width;
    // Shkronjat rriten me letrën: 8 pika në 46 mm, 9,4 në 70 mm.
    final size = (8 + (w / _mm - 46) * .058).clamp(7.0, 9.6) * scale;
    final doc = pw.Document(theme: await _fonts());
    pw.Widget text(PLine l) {
      final style = pw.TextStyle(fontSize: size * (l.big ? 1.6 : l.small ? .78 : 1), fontWeight: l.bold ? pw.FontWeight.bold : pw.FontWeight.normal);
      return pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: .9),
        child: pw.DefaultTextStyle.merge(
          style: style,
          // Emri i gjatë i marketit zvogëlohet, nuk thyhet në mes të fjalës.
          child: l.center
              ? l.big && !l.left.contains(' ') ? pw.Center(child: pw.FittedBox(fit: pw.BoxFit.scaleDown, child: pw.Text(l.left))) : pw.Text(l.left, textAlign: pw.TextAlign.center)
              : pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                  pw.Expanded(child: pw.Text(l.left)),
                  if (l.right.isNotEmpty) pw.Padding(padding: const pw.EdgeInsets.only(left: 5), child: pw.ConstrainedBox(constraints: pw.BoxConstraints(maxWidth: w * .66), child: pw.FittedBox(fit: pw.BoxFit.scaleDown, child: pw.Text(l.right)))),
                ]),
        ),
      );
    }

    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat(at.page, double.infinity, marginLeft: at.left, marginRight: at.page - at.left - w, marginTop: 2 * _mm, marginBottom: 5 * _mm),
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, mainAxisSize: pw.MainAxisSize.min, children: [
        for (final l in lines)
          switch (l.kind) {
            PKind.logo => pw.Padding(padding: const pw.EdgeInsets.only(bottom: 5), child: pw.Center(child: pw.ConstrainedBox(constraints: pw.BoxConstraints(maxWidth: w * .62, maxHeight: 19 * _mm), child: pw.Image(pw.MemoryImage(l.logo!), fit: pw.BoxFit.contain)))),
            PKind.qr => pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: 6), child: pw.Center(child: pw.BarcodeWidget(barcode: Barcode.qrCode(), data: l.left, width: min(w * .82, 46 * _mm), height: min(w * .82, 46 * _mm), drawText: false))),
            PKind.rule => pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: 4), child: pw.Divider(height: 1, thickness: .7, borderStyle: pw.BorderStyle.dashed)),
            PKind.edges => pw.Container(height: 26, decoration: const pw.BoxDecoration(border: pw.Border(left: pw.BorderSide(width: 1.4), right: pw.BorderSide(width: 1.4)))),
            PKind.text => text(l),
          },
      ]),
    ));
    return doc.save();
  }

  Future<void> receipt(J r, J business, J? store, {bool drawer = false}) => lines(receiptLines(r, business, store, logo: logo(business.s('id'))), 'Fatura', drawer: drawer);

  /// Prova e printerit: vijat anash tregojnë a është fatura brenda letrës.
  Future<void> trial(J business) => lines([
        if (logo(business.s('id')) case final l?) PLine.logo(l),
        PLine.center(business.s('name'), big: true),
        const PLine.rule(),
        const PLine.edges(),
        const PLine.center('Vijat anash duhet të shihen të dyja', small: true),
        const PLine.rule(),
        const PLine('Shkronjat ë, ç dhe €', '1,20 €'),
        const PLine('TOTALI', '1,20 €', true),
        const PLine.rule(),
        const PLine.center('Prova e printerit'),
      ], 'Prova');

  Future<void> lines(List<PLine> lines, String name, {bool drawer = false}) async {
    if (network) return _socket(escPos(lines, cols: narrow ? 32 : 48, drawer: drawer && local.flag('drawer'), shift: shift, tall: scale > 1));
    await _pdf((f) => linesPdf(lines, f), name, 'printer');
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

  /// Printerët e kompjuterit dhe printimi pa dritare; provat i zëvendësojnë.
  Future<List<Printer>> Function() printers = Printing.listPrinters;
  FutureOr<bool> Function(Printer p, LayoutCallback layout, String name) direct = (p, layout, name) => Printing.directPrintPdf(printer: p, onLayout: layout, name: name, usePrinterSettings: true);

  /// I zgjedhuri te Cilësimet, përndryshe kryesori i sistemit.
  Future<Printer?> chosen(String key) async {
    final all = await printers(), url = local.get(key);
    if (url != null) return all.where((p) => p.url == url).firstOrNull ?? (throw const Fail('Printeri i zgjedhur nuk u gjet. Zgjidheni përsëri te Cilësimet.'));
    return all.where((p) => p.isDefault).firstOrNull ?? (all.length == 1 ? all.first : null);
  }

  /// Në kompjuter printon menjëherë, pa asnjë dritare. Në telefon dritarja është e sistemit dhe nuk anashkalohet.
  Future<void> _pdf(Future<Uint8List> Function(PdfPageFormat) build, String name, String key) async {
    if (desktop) {
      final p = await chosen(key);
      if (p == null) throw const Fail('Nuk ka printer. Lidheni printerin dhe zgjidheni te Cilësimet.');
      if (!await direct(p, build, name)) throw const Fail('Printimi nuk u krye. Kontrolloni letrën dhe a është i ndezur printeri.');
      return;
    }
    await Printing.layoutPdf(onLayout: build, name: name);
  }

  /// Dritarja e Windows-it me cilësimet e vetë printerit (letra, cilësia, prerja).
  Future<void> setup() async {
    final p = await chosen('printer');
    if (p == null) throw const Fail('Nuk ka printer. Lidheni printerin dhe zgjidheni te Cilësimet.');
    await Process.start('rundll32.exe', ['printui.dll,PrintUIEntry', '/e', '/n', p.name], mode: ProcessStartMode.detached);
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

  Future<void> labels(List<J> list) async => _pdf((_) => labelsPdf(list), 'Etiketa', 'labelPrinter');
}

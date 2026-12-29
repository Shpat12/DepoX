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
import 'fiscal.dart';
import 'json.dart';
import 'local.dart';
import 'logo.dart';
import 'money.dart';

const kMethods = {'cash': 'Cash', 'card': 'Kartelë', 'credit': 'Borxh', 'till': 'Nga arka', 'bank': 'Bankë', 'return': 'Mall i kthyer'};

/// Reklama në fund të çdo fature.
const kAdvert = ('MarketetOS', 'Program për markete', 'Tel. 043 505 299');

enum PKind { text, rule, qr, logo, edges, cols, mark, line, hash }

/// Një rresht fature; i njëjti dokument shkon te PDF dhe te printeri termik.
class PLine {
  const PLine(this.left, [this.right = '', this.big = false]) : kind = PKind.text, center = false, bold = big, small = false, logo = null, mid = null;
  const PLine.bold(this.left, [this.right = '']) : kind = PKind.text, big = false, center = false, bold = true, small = false, logo = null, mid = null;
  const PLine.center(this.left, {this.big = false, bool bold = false, this.small = false}) : kind = PKind.text, right = '', center = true, bold = big || bold, logo = null, mid = null;
  const PLine.qr(this.left) : kind = PKind.qr, right = '', big = false, center = true, bold = false, small = false, logo = null, mid = null;
  const PLine.rule() : kind = PKind.rule, left = '', right = '', big = false, center = false, bold = false, small = false, logo = null, mid = null;
  const PLine.logo(Uint8List this.logo) : kind = PKind.logo, left = '', right = '', big = false, center = true, bold = false, small = false, mid = null;

  /// Vija te të dy skajet, për provën e pozicionit.
  const PLine.edges() : kind = PKind.edges, left = '', right = '', big = false, center = false, bold = false, small = false, logo = null, mid = null;

  /// Tri kolona: artikulli, sasia dhe çmimi, shuma. Emri që nuk zë në kolonën e vet merr rreshtin e vet.
  const PLine.cols(this.left, String this.mid, this.right) : kind = PKind.cols, big = false, center = false, bold = false, small = false, logo = null;

  /// Shenja e ministrisë: 17,5 × 9,9 mm; ATK-ja kërkon 15 × 8 deri 20 × 10 mm.
  const PLine.mark(Uint8List this.logo) : kind = PKind.mark, left = '', right = '', big = false, center = true, bold = false, small = false, mid = null;

  /// Vijë e plotë, dhe vija me «#» si te shembujt e ATK-së.
  const PLine.line() : kind = PKind.line, left = '', right = '', big = false, center = false, bold = false, small = false, logo = null, mid = null;
  const PLine.hash() : kind = PKind.hash, left = '', right = '', big = false, center = false, bold = false, small = false, logo = null, mid = null;
  final PKind kind;
  final String left, right;
  final String? mid;
  final bool big, center, bold, small;
  final Uint8List? logo;
}

/// Fatura e zakonshme, kur marketi nuk lëshon kupon fiskal me këtë program.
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
    if (b.sn('receiptFooter') case final f?) PLine.center(f),
    const PLine.center('Ky dokument nuk është kupon fiskal', small: true),
    const PLine.rule(),
    PLine.center(kAdvert.$1, bold: true),
    PLine.center(kAdvert.$2, small: true),
    PLine.center(kAdvert.$3, bold: true),
  ];
}

/// Numrat në kupon shkruhen me pikë, si te shembujt e ATK-së.
String _dot(double v) => v.toStringAsFixed(2);
String _many(double v) => v.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');
String _when(String iso) {
  final d = DateTime.parse(iso).toLocal();
  String p(int n) => '$n'.padLeft(2, '0');
  return '${p(d.day)}/${p(d.month)}/${d.year} ${p(d.hour)}:${p(d.minute)}';
}

const _paid = {'cash': 'KESH', 'card': 'POS', 'credit': 'BORXH'};

/// Kuponi fiskal sipas shtojcës «F» të kërkesave të ATK-së: i rregullt, kthim ose anulim.
/// [sale]: shitja me artikujt dhe pagesat; [coupon]: kuponi që printohet; [back]: kthimi (artikujt e kthyer, dhe sa ishte kthyer më herët te «earlier»).
List<PLine> couponLines(J sale, J coupon, J b, J? store, {Uint8List? logo, Uint8List? mark, bool copy = false, J? back}) {
  final registered = b.b('vatRegistered'), type = coupon.i('type'), live = coupon.s('mode') == 'live', items = Fiscal.grouped(sale.l('items'));
  final sold = type == kSale ? null : sale.l('coupons').where((c) => c.i('type') == kSale).firstOrNull;
  String? pick(String k) => store?.sn(k) ?? b.sn(k);
  String letter(J i) => rateLetter(registered ? i.n('vatRate') : 0, registered: registered);
  final sums = <String, ({int gross, double rate})>{};
  for (final i in items) {
    final k = letter(i), old = sums[k];
    sums[k] = (gross: (old?.gross ?? 0) + cents(i.n('total')), rate: registered ? i.n('vatRate') : 0);
  }
  final rates = [for (final e in (sums.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))) (letter: e.key, rate: e.value.rate, tax: vatIn(e.value.gross, e.value.rate))];
  final total = cents(sale.n('total')), tax = rates.fold(0, (a, r) => a + r.tax);
  final who = type == kSale ? (sale.sn('cashier') ?? sale.s('userName'), sale.sn('staffNo')) : type == kCancel ? (sale.s('voidedByName'), sale.sn('voidedByNo')) : (back!.s('userName'), back.sn('staffNo'));
  List<PLine> list(List<J> l, {bool minus = false}) => [
        for (final i in l) ...[
          PLine.cols(i.s('name').toUpperCase(), '${_many(i.n('qty'))} X ${_dot(i.n('unitPrice'))}', '${minus ? '-' : ''}${_dot(i.n('total') + (minus ? 0 : i.n('discount')))} ${letter(i)}'),
          if (!minus && i.n('discount') > 0)
            () {
              final of = i.n('total') + i.n('discount'), pct = (i.n('discount') / of * 100).round();
              // Përqindja shkruhet vetëm kur është ajo që u zbrit vërtet.
              return PLine('Ulje${(cents(of) * pct / 100).round() == cents(i.n('discount')) ? ' $pct%' : ''}', '-${_dot(i.n('discount'))}  ');
            }(),
        ],
      ];
  final change = sale.has('tendered') ? cents(sale.n('tendered')) - cents(sale.l('payments').where((p) => p.s('method') == 'cash').fold(0.0, (a, p) => a + p.n('amount'))) : 0;
  final returned = back == null ? const <J>[] : Fiscal.grouped(back.l('items'));
  final title = switch (type) { kCancel => 'KUPON FISKAL I ANULUAR', kReturn => 'KUPON FISKAL KTHIMI', _ => 'KUPON FISKAL' };
  return [
    if (copy) const PLine.center('KOPJE E KUPONIT', big: true),
    if (logo != null) PLine.logo(logo),
    PLine.center(b.s('name').toUpperCase(), big: true),
    PLine.center('TATIMPAGUESI: ${(b.sn('legalName') ?? b.s('name')).toUpperCase()}'),
    if (store != null) PLine.center('EMRI I NJËSISË: ${store.s('name').toUpperCase()}'),
    if (pick('address') case final a?) PLine.center('ADRESA E NJËSISË: ${a.toUpperCase()}'),
    if (store?.sn('city') case final c?) PLine.center('VENDI: ${c.toUpperCase()}'),
    if (pick('phone') case final p?) PLine.center('TELEFONI: $p'),
    if (b.s('taxNumber').trim().isNotEmpty) PLine.center('NF-NUI: ${b.s('taxNumber')}', bold: true),
    if (registered && b.has('vatNumber')) PLine.center('NUMRI I TVSH-SË: ${b.s('vatNumber')}', bold: true),
    const PLine.hash(),
    PLine('', 'EMRI I PUNËTORIT: ${who.$1.toUpperCase()}${who.$2 == null ? '' : ' (Nr. ${who.$2!.padLeft(2, '0')})'}'),
    if (!live) const PLine.center('PROVË', big: true),
    PLine.center(title, big: true),
    if (coupon.b('offline')) const PLine.center('* * *  OFFLINE  * * *', big: true),
    if (type != kSale) PLine.center('KUPON FISKAL NR. ${coupon.i('reference')}'),
    if (sold != null) PLine.center('DATË: ${_when(sold.s('issuedAt'))}'),
    if (type == kCancel) PLine.center('ARSYEJA E ANULIMIT: ${sale.s('voidReason').toUpperCase()}'),
    if (sale.sn('customer') case final c?) PLine('KLIENTI', c),
    if (sale.sn('paperNo') case final n?) PLine('KUPONI NGA BLLOKU', n),
    const PLine.cols('ARTIKULLI', 'SASIA X ÇMIMI', 'SHUMA'),
    const PLine.line(),
    ...list(items),
    const PLine.line(),
    PLine('TOTALI PËR PAGESË', '${_dot(euro(total))}€', type != kReturn),
    if (sale.l('payments').length < 2) PLine('MËNYRA E PAGESËS', _paid[sale.l('payments').firstOrNull?.s('method')] ?? 'KESH')
    else for (final p in sale.l('payments')) PLine('MËNYRA E PAGESËS: ${_paid[p.s('method')] ?? ''}', '${_dot(p.n('amount'))}€'),
    if (change > 0 && type == kSale) ...[PLine('DHËNË', '${_dot(sale.n('tendered'))}€'), PLine.bold('KUSURI', '${_dot(euro(change))}€')],
    if (registered) for (final r in rates) PLine('TVSH ${r.letter} ${_many(r.rate)}%', '${_dot(euro(r.tax))}€'),
    PLine('TOTALI PA TVSH', '${_dot(euro(total - tax))}€'),
    if (type == kReturn) ...[
      const PLine.hash(),
      const PLine.center('KTHIMI I ARTIKUJVE'),
      const PLine.hash(),
      ...list(returned, minus: true),
      const PLine.line(),
      PLine('TOTALI I KTHIMIT', '-${_dot(back!.n('total'))}€'),
      if (back.n('earlier') > 0) PLine('KTHYER MË HERËT', '-${_dot(back.n('earlier'))}€'),
      if (back.sn('reason') case final x?) PLine('ARSYEJA', x),
      PLine('TOTALI I MBETUR', '${_dot(euro(total - cents(back.n('total')) - cents(back.n('earlier'))))}€', true),
    ],
    const PLine.rule(),
    PLine('', type == kReturn ? 'ARTIKUJ TË KTHYER - ${returned.length}' : 'ARTIKUJ - ${items.length}'),
    PLine('${coupon.i('no')}'.padLeft(10, '0')),
    PLine('DATA DHE ORA', _when(coupon.s('issuedAt'))),
    PLine('NR. IDENTIFIKUES I SEF', '${coupon.i('branch')}-${b.s('taxNumber').replaceAll(' ', '')}-${coupon.i('pos')}'),
    PLine.bold('NUIKF: ${coupon.s('verificationNo')}'),
    PLine.center('KUPON FISKAL DITOR NR. ${'${coupon.i('dayNo')}'.padLeft(4, '0')}'),
    PLine.qr(coupon.s('qr')),
    if (mark != null) PLine.mark(mark),
    const PLine.center('e-kupon', bold: true),
    if (b.sn('receiptFooter') case final f?) PLine.center(f),
    if (!live) const PLine.center('Ky dokument nuk është kupon fiskal', small: true),
    const PLine.rule(),
    PLine.center('${kAdvert.$1}, ${kAdvert.$3}', small: true),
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
    if (l.kind == PKind.mark) {
      o.add([0x1B, 0x61, 1, ...logoRaster(l.logo!, cols * 8), 10, 0x1B, 0x61, 0]);
      continue;
    }
    if (const {PKind.rule, PKind.line, PKind.hash}.contains(l.kind)) {
      o.add([0x1D, 0x21, 0, 0x1B, 0x61, 0, 0x1B, 0x45, 0, ...cp858((l.kind == PKind.hash ? '#' : l.kind == PKind.line ? '_' : '-') * cols), 10]);
      continue;
    }
    if (l.kind == PKind.cols) {
      o.add([0x1B, 0x61, 0, 0x1D, 0x21, size, 0x1B, 0x45, 0]);
      final r = cols < 40 ? 10 : 11, m = cols < 40 ? cols - r : 17, left = cols - r - m;
      if (left < 8 || l.left.length >= left) {
        var name = l.left;
        while (name.isNotEmpty) {
          final cut = min(cols, name.length), space = cut < name.length ? name.substring(0, cut).lastIndexOf(' ') : -1, at = space > cols ~/ 2 ? space : cut;
          o.add([...cp858(name.substring(0, at)), 10]);
          name = name.substring(at).trimLeft();
        }
        o.add([...cp858(' ' * left + l.mid!.padLeft(left == 0 ? 0 : m).padRight(m) + l.right.padLeft(r)), 10]);
      } else {
        o.add([...cp858(l.left.padRight(left) + l.mid!.padLeft(m) + l.right.padLeft(r)), 10]);
      }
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
    var left = l.left, right = l.right;
    if (right.length > width) (left, right) = ('$left $right'.trim(), ''); // vlera që nuk zë në një rresht thyhet si tekst
    // Teksti i gjatë thyhet; shuma qëndron gjithmonë e plotë në rreshtin e fundit, djathtas.
    final room = right.isEmpty ? width : width - right.length - 1;
    while (left.length > (room < 1 ? width : room)) {
      final cut = left.length < width ? left.length : width;
      final space = left.substring(0, cut).trimRight().lastIndexOf(' ');
      final at = space > width ~/ 2 ? space : cut;
      o.add([...cp858(left.substring(0, at)), 10]);
      left = left.substring(at).trimLeft();
    }
    o.add([...cp858(right.isEmpty ? left : left.padRight(width - right.length) + right), 10]);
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
  Future<pw.ThemeData> fonts() async => _theme ??= pw.ThemeData.withFont(
      base: pw.Font.ttf(await rootBundle.load('assets/fonts/Inter-Regular.ttf')), bold: pw.Font.ttf(await rootBundle.load('assets/fonts/Inter-Bold.ttf')));

  Future<Uint8List> linesPdf(List<PLine> lines, [PdfPageFormat format = PdfPageFormat.a4]) async {
    final at = placeOn(format, paper: paper, shift: shift.toDouble()), w = at.width;
    // Shkronjat rriten me letrën: 8 pika në 46 mm, 9,4 në 70 mm.
    final size = (8 + (w / _mm - 46) * .058).clamp(7.0, 9.6) * scale;
    final doc = pw.Document(theme: await fonts());
    pw.Widget text(PLine l) {
      // Etiketa e shkurtër («TOTALI PËR PAGESË») zvogëlohet pak në vend që të thyhet në dy rreshta.
      final room = w / _mm / size * (l.left == l.left.toUpperCase() ? 5.0 : 5.5) / (l.big ? 1.75 : 1), used = l.left.length + l.right.length + 2, fit = l.center || l.right.isEmpty || l.left.length > 24 ? 1.0 : (room / used).clamp(.72, 1.0);
      final style = pw.TextStyle(fontSize: size * fit * (l.big ? 1.6 : l.small ? .78 : 1), fontWeight: l.bold ? pw.FontWeight.bold : pw.FontWeight.normal);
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

    pw.Widget cols(PLine l) {
      final style = pw.TextStyle(fontSize: size), narrow = w < 60 * _mm, own = narrow || l.left.length > 20;
      final last = pw.SizedBox(width: w * .24, child: pw.Text(l.right, textAlign: pw.TextAlign.right, style: style));
      pw.Widget fit(String t) => pw.FittedBox(fit: pw.BoxFit.scaleDown, child: pw.Text(t, style: style));
      return pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: .9), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        if (own) pw.Text(l.left, style: style),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(child: own ? pw.SizedBox() : pw.Text(l.left, style: style)),
          pw.SizedBox(width: w * (narrow ? .5 : .32), child: pw.Center(child: fit(l.mid!))),
          last,
        ]),
      ]));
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
            PKind.line => pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: 2), child: pw.Divider(height: 1, thickness: .9)),
            PKind.hash => pw.Container(height: size, alignment: pw.Alignment.center, child: pw.FittedBox(fit: pw.BoxFit.fitWidth, child: pw.Text('#' * 58, style: pw.TextStyle(fontSize: size * .7)))),
            PKind.mark => pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: 3), child: pw.Center(child: pw.Image(pw.MemoryImage(l.logo!), width: 17.5 * _mm))),
            PKind.cols => cols(l),
            PKind.text => text(l),
          },
      ]),
    ));
    return doc.save();
  }

  Future<void> receipt(J r, J business, J? store, {bool drawer = false}) => lines(receiptLines(r, business, store, logo: logo(business.s('id'))), 'Fatura', drawer: drawer);

  /// Shenja «RKS MF» e kuponit fiskal.
  Uint8List? _mark;
  Future<Uint8List> mark() async => _mark ??= (await rootBundle.load('assets/sef/rks.png')).buffer.asUint8List();

  Future<List<PLine>> couponPaper(J sale, J coupon, J business, J? store, {bool copy = false, J? back}) async => couponLines(sale, coupon, business, store, logo: logo(business.s('id')), mark: await mark(), copy: copy, back: back);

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

  /// Printerët që nuk e njohin pyetjen për gjendjen: nuk pyeten përsëri derisa programi të rihapet.
  final _mute = <String>{};

  /// Pyet printerin (DLE EOT 2 dhe 4) a ka letër dhe a është i mbyllur kapaku. Pa këtë, kuponi do të quhej i printuar edhe kur letra ka mbaruar.
  Future<void> _ready(Socket s, String address) async {
    if (_mute.contains(address)) {
      s.listen((_) {}, onError: (_) {}); // përgjigjet e vonuara lexohen dhe harrohen
      return;
    }
    final got = <int>[], done = Completer<void>();
    void end([_]) => done.isCompleted ? null : done.complete();
    s.listen((b) {
      got.addAll(b);
      if (got.length >= 2) end();
    }, onError: end, onDone: end);
    s.add(const [0x10, 0x04, 2, 0x10, 0x04, 4]);
    await done.future.timeout(const Duration(milliseconds: 900), onTimeout: () {});
    // Çdo përgjigje e vërtetë ka këta bitë: 0xx1xx10.
    if (got.length < 2 || got.take(2).any((b) => b & 0x93 != 0x12)) {
      _mute.add(address);
      return;
    }
    if (got[0] & 0x04 != 0) throw const Fail('Kapaku i printerit është i hapur. Mbylleni dhe printoni përsëri.');
    if (got[0] & 0x20 != 0 || got[1] & 0x60 != 0) throw const Fail('Printerit i ka mbaruar letra. Vendosni letër dhe printoni përsëri.');
    if (got[0] & 0x40 != 0) throw const Fail('Printeri tregon gabim. Fikeni, ndizeni dhe printoni përsëri.');
  }

  Future<void> _socket(Uint8List data) async {
    final address = (local.get('printerIp') ?? '').split(':');
    if (address.first.isEmpty) throw const Fail('Vendosni adresën e printerit te Cilësimet.');
    Socket? s;
    try {
      s = await Socket.connect(address.first, address.length > 1 ? int.tryParse(address[1]) ?? 9100 : 9100, timeout: const Duration(seconds: 4));
      await _ready(s, address.join(':'));
      s.add(data);
      await s.flush().timeout(const Duration(seconds: 6));
      await s.close().timeout(const Duration(seconds: 6));
    } on Fail {
      rethrow;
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
    final doc = pw.Document(theme: await fonts());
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

  /// Printeri A4 zgjidhet gjithmonë me dorë: kryesori i kompjuterit te një market është zakonisht printeri i kuponëve.
  bool get hasA4 => !desktop || local.get('a4Printer') != null;
  Future<void> a4(Future<Uint8List> Function(PdfPageFormat) build, String name) async {
    if (!hasA4) throw const Fail('Zgjidhni printerin A4 te Cilësimet, ose ruajeni si PDF.');
    await _pdf(build, name, 'a4Printer');
  }

  Future<void> labels(List<J> list) async => _pdf((_) => labelsPdf(list), 'Etiketa', 'labelPrinter');
}

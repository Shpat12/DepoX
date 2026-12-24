import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/dates.dart';
import '../core/invoice.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/ocr.dart';
import '../core/pdf.dart';
import '../core/session.dart';
import '../files.dart';
import '../theme.dart';
import '../ui.dart';

/// Një rresht i gatshëm për pranimin: sasia në njësinë e stokut dhe kostoja e një njësie, me TVSH.
typedef Taken = ({J product, double qty, double cost});

/// Çka del nga leximi i faturës. [names] mbahen mend për faturën tjetër të të njëjtit distributor.
class Reading {
  Reading(this.doc);
  final Doc doc;
  String supplier = '', number = '', date = '', due = '';
  List<Taken> rows = [];
  List<Map<String, dynamic>> names = [];
}

/// Leximi nga foto është opsion i pajisjes: modeli punon këtu, pa internet, dhe zë memorie vetëm gjatë leximit.
bool get photoReading => local.flag('ocr');

typedef _Page = ({List<Word> words, ui.Image? picture});

Future<List<_Page>> _read(BuildContext context, Doc d, void Function(String) say) async {
  final photos = <Uint8List>[];
  if (d.name.toLowerCase().endsWith('.pdf')) {
    final words = await pdfWords(d.bytes);
    if (words.length > 15 && words.any((w) => RegExp(r'\d').hasMatch(w.text))) return [(words: words, picture: null)];
    photos.addAll(await pdfPhotos(d.bytes));
  } else {
    photos.add(d.bytes);
  }
  if (!photoReading) {
    if (!context.mounted || !await ask(context, 'Leximi nga foto', text: 'Fatura lexohet në këtë pajisje, pa internet. Zgjat disa sekonda dhe përdor deri 1 GB memorie, vetëm gjatë leximit. Kur pajisja nuk mundet, fatura i dërgohet një pajisjeje tjetër të marketit, ose serverit tuaj; ata nuk e ruajnë. Mund ta fikni te Cilësimet.', submit: 'Ndize', onOk: (_) async {})) throw const Fail('Leximi nga foto është i fikur.');
    local.setFlag('ocr', true);
  }
  final out = <_Page>[];
  var helper = '';
  for (final p in photos) {
    final OcrPage r;
    try {
      final x = await photoReader(p, say);
      r = x.page;
      if (x.by.isNotEmpty) helper = x.by;
    } on FormatException {
      throw const Fail('Fotoja nuk u hap. Provoni një tjetër.');
    }
    if (r.words.length < 12 || r.sure < .75) throw const Fail('Fotoja nuk lexohet mirë. Vendoseni faturën në dritë, drejt dhe tërë brenda pamjes, dhe fotografojeni përsëri.');
    out.add((words: r.words, picture: await decodeImageFromList(r.picture)));
  }
  if (helper.isNotEmpty) toast('Faturën e lexoi ${helper == 'serveri' ? helper : '«$helper»'}.');
  return out;
}

/// Zgjedh faturën, e lexon dhe e tregon për kontroll. Null kur përdoruesi e mbyll.
Future<Reading?> readInvoiceFile(BuildContext context, {required List<J> products, required List<J> suppliers, required String supplier, required Future<String?> Function(String name, String tax) addSupplier, Future<J?> Function(String name, String barcode)? addProduct}) async {
  final d = await pickInvoice(context);
  if (d == null || !context.mounted) return null;
  final pages = await _waiting(context, (say) => _read(context, d, say));
  if (pages == null || !context.mounted) return null;
  return modal<Reading>(context, 'Kontrolloni faturën', wide: true, (m) => _Review(d, pages, products, suppliers, supplier, addSupplier, addProduct));
}

Future<T?> _waiting<T>(BuildContext context, Future<T> Function(void Function(String) say) f) async {
  final nav = Navigator.of(context, rootNavigator: true);
  final text = ValueNotifier('Po lexohet fatura…');
  var open = true;
  showDialog<void>(context: context, barrierDismissible: false, builder: (_) => PopScope(canPop: false, child: Dialog(child: Padding(padding: const EdgeInsets.all(26), child: Row(mainAxisSize: MainAxisSize.min, children: [const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 3)), const SizedBox(width: 16), Flexible(child: ValueListenableBuilder(valueListenable: text, builder: (_, s, _) => Text(s)))]))))).then((_) => open = false).ignore();
  try {
    return await f((s) => text.value = s);
  } on Exception catch (e) {
    fail(e);
    return null;
  } finally {
    if (open) nav.pop();
  }
}

class _Row {
  _Row(this.r) : q = numText(r.qty), p = numText(r.price);
  final InvoiceRow r;
  String q, p, factor = '1';
  J? product;
  bool sure = false, touched = false;
  double get qty => parseNum(q) ?? 0;
  double get price => parseNum(p) ?? 0;
  double get per => parseNum(factor) ?? 0;

  /// Rreshti del, ose njeriu e ka ndryshuar vetë.
  bool get fine => r.ok || touched;
}

class _Review extends StatefulWidget {
  const _Review(this.doc, this.pages, this.products, this.suppliers, this.supplier, this.addSupplier, this.addProduct);
  final Doc doc;
  final List<_Page> pages;
  final List<J> products, suppliers;
  final String supplier;
  final Future<String?> Function(String name, String tax) addSupplier;
  final Future<J?> Function(String name, String barcode)? addProduct;
  @override
  State<_Review> createState() => _ReviewState();
}

class _ReviewState extends State<_Review> {
  late final pages = [...widget.pages];
  late final products = [...widget.products], suppliers = [for (final s in widget.suppliers) (s.s('id'), s.s('name'))];
  late Invoice inv;
  List<_Row> rows = [];
  String supplier = '', date = '', due = '';
  bool net = false;
  final number = ctl();
  List<J> known = [], codes = [];

  @override
  void initState() {
    super.initState();
    parse();
    number.text = inv.number;
    // Data e ardhshme ose shumë e vjetër është gabim leximi.
    date = inv.date.compareTo(today(1)) <= 0 && inv.date.compareTo(today(-400)) > 0 ? inv.date : today();
    due = inv.due.compareTo(date) >= 0 ? inv.due : '';
    choose(widget.supplier.isNotEmpty ? widget.supplier : _found());
  }

  void parse() {
    inv = readInvoice([for (final (i, p) in pages.indexed) for (final w in p.words) Word(w.text, w.x0, w.y0, w.x1, w.y1, w.h, page: i * 100 + w.page, sure: w.sure)]);
    net = inv.net;
    rows = [for (final r in inv.rows) _Row(r)];
    match();
  }

  String get _tax => inv.taxes.where((t) => t != session.business.sn('taxNumber')?.trim()).firstOrNull ?? '';
  String _found() {
    final tax = _tax, head = nameKey(inv.head);
    return widget.suppliers.where((s) => tax.isNotEmpty && s.s('taxNumber').trim() == tax).firstOrNull?.s('id') ?? widget.suppliers.where((s) => s.s('name').trim().length > 3 && ' $head '.contains(' ${nameKey(s.s('name'))} ')).firstOrNull?.s('id') ?? '';
  }

  Future<void> choose(String id) async {
    supplier = id;
    if (id.isEmpty) return;
    if (local.get('net:$id') case final n?) net = n == '1';
    Future<Object?> get(String path) => api.read(path).then<Object?>((r) => r.data).catchError((_) => null);
    final [a, b] = await Future.wait([get('/supply/names?supplierId=$id'), get('/supply/suppliers/$id')]);
    if (!mounted || supplier != id) return;
    setState(() {
      known = a is List ? J.list(a) : [];
      codes = b is Map ? J.of(b).l('catalog') : [];
      match();
    });
  }

  void match() {
    for (final x in rows.where((x) => !x.touched)) {
      final m = matchRow(x.r, products, known: known, codes: codes);
      x
        ..product = m.product
        ..sure = m.sure
        ..factor = numText(m.factor);
    }
  }

  double rate(_Row x) => x.r.vat ?? x.product?.nn('vatRate') ?? session.business.n('defaultVat');
  double cost(_Row x) => x.per <= 0 ? 0 : (x.price * (1 - x.r.off / 100) * (net ? 1 + rate(x) / 100 : 1) / x.per * 10000 + 1e-7).round() / 10000;
  double value(_Row x) => round3((x.qty * x.price * (1 - x.r.off / 100) * 100 + 1e-7).round() / 100);

  Future<void> pick(_Row x) => modal<void>(context, 'Cili produkt është?', (m) => Gap([
        Text('Në faturë: ${x.r.name}', style: const TextStyle(fontWeight: FontWeight.w600)),
        ProductSearch(products, (p) {
          Navigator.pop(m);
          setState(() => x
            ..product = p
            ..sure = true);
        }),
        for (final p in ([...products]..sort((a, b) => alike(x.r.name, b.s('name')).compareTo(alike(x.r.name, a.s('name'))))).take(4).where((p) => alike(x.r.name, p.s('name')) > .3))
          Btn(p.s('name'), () {
            Navigator.pop(m);
            setState(() => x
              ..product = p
              ..sure = true);
          }),
        if (widget.addProduct != null) Btn('Krijo produkt të ri', () async {
          Navigator.pop(m);
          final p = await widget.addProduct!(x.r.name, x.r.barcode);
          if (p != null && mounted) {
            setState(() {
              products.add(p);
              x
                ..product = p
                ..sure = true;
            });
          }
        }, icon: LucideIcons.plus),
      ]));

  Future<void> save() async {
    if (rows.isEmpty) throw const Fail('Nuk mbeti asnjë rresht.');
    for (final x in rows) {
      if (x.product == null) throw Fail('«${x.r.name}»: zgjidhni produktin, ose hiqeni rreshtin.');
      if (x.qty <= 0 || x.per <= 0) throw Fail('«${x.r.name}»: kontrolloni sasinë.');
    }
    final red = rows.where((x) => !x.fine).toList(), guess = rows.where((x) => !x.sure).toList();
    if (!await sure(context, [
      if (red.isNotEmpty) '${red.length == 1 ? '«${red.first.r.name}» nuk del' : '${red.length} rreshta nuk dalin'} me llogari: sasia × çmimi nuk jep vlerën e faturës.',
      for (final x in guess.take(6)) '«${x.r.name}» po hyn si «${x.product!.s('name')}».',
      if (guess.length > 6) 'Edhe ${guess.length - 6} produkte të tjera janë vetëm propozime.',
      if (inv.total != null && !inv.adds) 'Shuma e rreshtave nuk jep totalin e faturës, ${money(inv.total)}: ndoshta mungon një rresht.',
    ])) {
      return;
    }
    local.set('net:$supplier', net ? '1' : '0');
    final out = Reading(widget.doc)
      ..supplier = supplier
      ..number = number.text.trim()
      ..date = date
      ..due = due
      ..rows = [for (final x in rows) (product: x.product!, qty: round3(x.qty * x.per), cost: cost(x))]
      ..names = [for (final x in {for (final x in rows) if (nameKey(x.r.name).isNotEmpty) nameKey(x.r.name): x}.entries) {'name': x.key, 'productId': x.value.product!.s('id'), 'factor': x.value.per, 'code': x.value.r.code.isEmpty ? null : x.value.r.code}];
    if (mounted) Navigator.pop(context, out);
  }

  @override
  Widget build(BuildContext context) {
    final bad = rows.where((x) => !x.fine).length, none = rows.where((x) => x.product == null).length;
    final adds = inv.adds;
    return FormBox(submit: 'Vazhdo te pranimi', onSave: save, children: [
      Sel('Distributori', supplier, suppliers, (v) => setState(() {
        choose(v);
      }), required: true, add: ('+ Distributor i ri', () async {
        final first = inv.head.split('\n').map((l) => l.split('  ').first.trim()).where((l) => l.length > 3 && RegExp(r'\p{L}{3}', unicode: true).hasMatch(l)).firstOrNull ?? '', id = await widget.addSupplier(first, _tax);
        if (id != null) suppliers.add((id, first));
        return id;
      })),
      Half(Txt('Nr. i faturës', number, plain: true)), Half(DateField('Data e faturës', date, (v) => setState(() => date = v), last: today(1))),
      Half(DateField('Afati për borxhin', due, (v) => setState(() => due = v), clear: true)),
      Half(Sel('Çmimet në faturë', net ? 'net' : 'gross', const [('gross', 'Me TVSH'), ('net', 'Pa TVSH')], (v) => setState(() => net = v == 'net'))),
      if (rows.isEmpty)
        const Note('Nuk u gjet asnjë produkt në këtë faturë. Vazhdoni me kërkim ose provoni një foto më të qartë.', bad: true)
      else
        Note('${rows.length} rreshta të lexuar${bad > 0 ? ', $bad për kontroll' : ', të gjithë dalin'}${none > 0 ? ', $none pa produkt' : ''}.${inv.total == null ? '' : adds ? ' Totali ${money(inv.total)} përputhet.' : ' Totali i faturës ${money(inv.total)} nuk përputhet me rreshtat (${money(inv.sum)}).'}', bad: bad > 0 || inv.total != null && !adds),
      for (final x in rows) _card(x),
      if (pages.any((p) => p.picture != null)) Btn('Shto faqen tjetër', () async {
        final d = await pickInvoice(context);
        if (d == null || !context.mounted) return;
        final more = await _waiting(context, (say) => _read(context, d, say));
        if (more == null || !mounted) return;
        setState(() {
          pages.addAll(more);
          parse();
        });
      }, icon: LucideIcons.plus),
      const Muted('Numëroni mallin që erdhi: te pranimi mund ta ndryshoni sasinë, dhe dallimi nga fatura shënohet.', small: false),
    ]);
  }

  Widget _card(_Row x) {
    final p = context.p, r = x.r, pic = pages.elementAtOrNull(r.page ~/ 100)?.picture, hint = packHint(r), name = r.name;
    Widget field(String label, Widget w) => Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Muted(label), const SizedBox(height: 4), w]));
    return Container(
      key: ObjectKey(x), width: double.infinity, padding: const EdgeInsets.fromLTRB(12, 9, 8, 11),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: x.fine ? p.line : p.bad), color: x.fine ? null : p.badBg.withValues(alpha: .35)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(name.isEmpty ? 'Pa emër' : name, style: const TextStyle(fontWeight: FontWeight.w600))),
          Amount(money(value(x))),
          IcoBtn(LucideIcons.x, 'Hiq: $name', () => setState(() => rows.remove(x))),
        ]),
        if (pic != null && !x.fine) Padding(padding: const EdgeInsets.only(bottom: 8), child: AspectRatio(aspectRatio: pic.width / (r.bottom - r.top + 24).clamp(30, 400), child: CustomPaint(painter: _Strip(pic, r.top - 12, r.bottom + 12)))),
        if (!x.fine) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(r.guessed == null ? 'Sasia × çmimi nuk jep ${r.value == null ? 'vlerën, që nuk u lexua' : money(r.value)}. Kontrolloni numrat.' : 'Nuk u lexua ${r.guessed}; u llogarit nga të tjerat. Kontrollojeni.', style: TextStyle(color: p.bad, fontSize: 13))),
        Row(children: [
          Expanded(child: Btn(x.product?.s('name') ?? 'Zgjidh produktin', () => pick(x), icon: x.product == null ? LucideIcons.search : LucideIcons.link, small: true)),
          if (x.product != null && !x.sure) const Padding(padding: EdgeInsets.only(left: 8), child: Pill('Propozim', Tone.warn)),
        ]),
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 9, children: [
          field('Sasia${r.unit.isEmpty ? '' : ' (${r.unit})'}', Cell('Sasia në faturë: $name', x.q, (v) => setState(() => x
            ..touched = x.touched || v != x.q
            ..q = v))),
          field('Çmimi', Cell('Çmimi në faturë: $name', x.p, (v) => setState(() => x
            ..touched = x.touched || v != x.p
            ..p = v), dec: 4, weight: false)),
          field('Copë për njësi', Cell('Copë për njësi: $name', x.factor, (v) => setState(() => x.factor = v))),
        ]),
        if (hint != null && x.per == 1) Padding(padding: const EdgeInsets.only(top: 6), child: Row(children: [
          Expanded(child: Muted(hint == 0 ? 'Fatura e mat me «${r.unit}». Sa ${x.product?.s('unit') ?? 'copë'} ka brenda?' : 'Duket pako me $hint copë.')),
          if (hint > 1) Btn('Po, $hint copë', () => setState(() => x.factor = '$hint'), small: true),
        ])),
        if (x.product case final b? when x.per > 0 && x.qty > 0) Padding(padding: const EdgeInsets.only(top: 6), child: Muted('Në stok: ${qty(round3(x.qty * x.per))} ${b.s('unit')}, nga ${money(cost(x))} me TVSH')),
      ]),
    );
  }
}

/// Pjesa e fotos ku është rreshti, që numrat të krahasohen pa e kërkuar letrën.
class _Strip extends CustomPainter {
  _Strip(this.pic, this.top, this.bottom);
  final ui.Image pic;
  final double top, bottom;
  @override
  void paint(Canvas canvas, Size size) => canvas.drawImageRect(pic, Rect.fromLTRB(0, top.clamp(0, pic.height - 1), pic.width.toDouble(), bottom.clamp(1, pic.height.toDouble())), Offset.zero & size, Paint()..filterQuality = FilterQuality.medium);
  @override
  bool shouldRepaint(_Strip o) => o.pic != pic || o.top != top;
}

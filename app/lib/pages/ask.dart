import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/ask.dart';
import '../core/barcode.dart';
import '../core/dates.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/session.dart';
import '../scanner.dart';
import '../shell.dart';
import '../theme.dart';
import '../ui.dart';
import 'products.dart';
import 'stock.dart';
import 'supply.dart' show readyOrder;

/// Fusha te shiriti lart. Është vetëm buton: teksti shkruhet te kutia që hapet, që skaneri të mos shkruajë kurrë këtu vetë.
class AskField extends StatelessWidget {
  const AskField(this.onTap, {super.key});
  final void Function() onTap;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        if (c.maxWidth < 170) return IcoBtn(LucideIcons.search, 'Kërko ose pyet', onTap);
        final p = context.p;
        return Semantics(
          button: true, label: 'Kërko ose pyet', excludeSemantics: true,
          child: Material(
            color: p.surface, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: p.line, width: 1.5)), clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 460), padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                child: Row(children: [Icon(LucideIcons.search, size: 18, color: p.brand), const SizedBox(width: 10), const Expanded(child: Muted('Kërko ose pyet', small: false)), if (c.maxWidth > 300 && !isPhoneOs) const Muted('Ctrl + K')]),
              ),
            ),
          ),
        );
      });
}

Future<void> askBox(BuildContext context) => showDialog<void>(
      context: context, useSafeArea: false,
      builder: (c) {
        final size = MediaQuery.sizeOf(c), full = size.width < 600;
        return Dialog(
          alignment: Alignment.topCenter, insetPadding: full ? EdgeInsets.zero : const EdgeInsets.fromLTRB(24, 8, 24, 24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(full ? 0 : 16)),
          backgroundColor: c.p.surface, surfaceTintColor: Colors.transparent, clipBehavior: Clip.antiAlias,
          child: SafeArea(child: ConstrainedBox(constraints: BoxConstraints(maxWidth: full ? size.width : 640, minHeight: full ? size.height : 0), child: const _AskBox())),
        );
      },
    );

/// Veprimet që hapen drejt nga kutia; fjalët e tjera me të cilat gjenden janë pas emrit.
typedef _Act = ({String label, String words, List<String> perms, IconData icon, String page, String what});
const List<_Act> _acts = [
  (label: 'Prano mall', words: 'pranim furnizim fature hyrje', perms: ['supply.manage'], icon: LucideIcons.truck, page: 'supply', what: 'receive'),
  (label: 'Porosi e re', words: 'porosit', perms: ['supply.manage'], icon: LucideIcons.clipboardList, page: 'supply', what: 'order'),
  (label: 'Produkt i ri', words: 'shto artikull mall', perms: ['products.manage'], icon: LucideIcons.packagePlus, page: 'products', what: 'new'),
  (label: 'Shpenzim i ri', words: 'shto qira rryma pages', perms: ['expenses.manage'], icon: LucideIcons.wallet, page: 'finance', what: 'new'),
  (label: 'Klient i ri', words: 'shto', perms: ['customers.manage'], icon: LucideIcons.userPlus, page: 'customers', what: 'new'),
  (label: 'Biznes i ri', words: 'shto fature tatimore nui kompani', perms: ['customers.manage'], icon: LucideIcons.building, page: 'customers', what: 'firm'),
  (label: 'Faturat e muajit', words: 'fature tatimore biznes lesho presin', perms: ['customers.manage'], icon: LucideIcons.fileText, page: 'customers', what: 'waiting'),
  (label: 'Lista e stokut (Excel)', words: '31 dhjetor kontabilisti bilanci fundi i vitit', perms: ['products.cost'], icon: LucideIcons.fileSpreadsheet, page: 'reports', what: 'stock'),
  (label: 'Distributor i ri', words: 'shto furnitor firme', perms: ['supply.manage'], icon: LucideIcons.building2, page: 'supply', what: 'new'),
  (label: 'Inventarizim, numëro stokun', words: 'inventar numerim', perms: ['stock.adjust'], icon: LucideIcons.clipboardCheck, page: 'stock', what: 'inv'),
];

/// Fjalë të tjera për faqet, përveç emrit të tyre.
const _also = {
  'home': 'fillimi ballina', 'pos': 'kasa shitje shit', 'sales': 'historia e shitjeve faturat kuponat kthim anulim', 'shifts': 'turni raporti ditor', 'products': 'artikujt cmimet etiketat barkodet kategorite importo', 'stock': 'depo skadencat levizjet transfer',
  'supply': 'distributoret porosite pranimet', 'customers': 'borxhet fletorja bizneset faturat tatimore nui', 'finance': 'shpenzimet fitimi', 'reports': 'statistikat grafiket kontabilisti excel viti', 'staff': 'punetoret rolet perdoruesit fjalekalimi', 'audit': 'aktivitetet kush beri',
  'settings': 'printeri pajisja pin logoja fatura reklama pikat arkat kopja perditeso versioni serveri siguria tema',
};

const _needs = {
  Ask.profit: ['reports.view', 'products.cost'], Ask.top: ['reports.view'], Ask.seller: ['reports.view'], Ask.dead: ['reports.view'], Ask.till: ['shifts.manage'], Ask.shortage: ['shifts.manage'],
  Ask.low: ['stock.view'], Ask.expiring: ['stock.view'], Ask.debtors: ['customers.manage'], Ask.spent: ['expenses.manage'],
};
bool _may(Ask a) => switch (a) { Ask.sales => session.canAny(['reports.view', 'sales.view', 'pos.sell']), Ask.owed => session.canAny(['supply.manage', 'supply.pay']), Ask.week => session.canAny(['supply.pay', 'expenses.manage']), _ => _needs[a]!.every(session.can) };

class _AskBox extends StatefulWidget {
  const _AskBox();
  @override
  State<_AskBox> createState() => _AskBoxState();
}

class _AskBoxState extends State<_AskBox> with Queries {
  final c = TextEditingController(), focus = FocusNode();
  late final goods = query(), people = query(), firms = query(), cats = query();
  final store = session.store;
  /// Financieri nuk i sheh produktet: kutia i shërben vetëm për faqet dhe pyetjet.
  final _goods = session.canAny(['products.manage', 'products.price', 'stock.view', 'stock.adjust', 'supply.manage', 'pos.sell']);
  String? open;
  void Function()? first;

  @override
  void initState() {
    super.initState();
    if (_goods) goods.use('/products?storeId=${store.s('id')}');
    if (session.can('customers.manage')) people.use('/customers');
    if (session.canAny(['supply.manage', 'supply.pay'])) firms.use('/supply/suppliers');
    if (session.can('products.manage')) cats.use('/categories');
  }

  @override
  void dispose() {
    c.dispose();
    focus.dispose();
    super.dispose();
  }

  /// Pa lidhje dhe pa kopje, çmimet dhe stoku merren nga katalogu i arkës.
  List<J> get products => goods.data != null ? goods.list : !_goods || goods.error == null ? const [] : switch (local.catalog(store.s('id'))) { final Map m => J.of(m).l('products'), _ => const [] };

  List<String> get recent => [for (final x in local.json(session.own('asked')) as List? ?? const []) '$x'];
  void remember() {
    final t = c.text.trim();
    if (t.length < 2 || isCode(t)) return;
    local.setJson(session.own('asked'), [t, ...recent.where((x) => fold(x) != fold(t))].take(5).toList());
  }

  void write(String t) {
    c.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
    setState(() => open = null);
    if (!isPhoneOs) focus.requestFocus();
  }

  void go(String page, [String? what, J? of]) {
    remember();
    Navigator.pop(context);
    goTo(page, what, of);
  }

  /// Pas një ndryshimi rifreskohen kutia, faqja poshtë saj dhe arka.
  void changed() => offline.sent.value++;

  J? byCode(String code) {
    for (final x in [code, ?twinCode(code)]) {
      if (products.where((p) => p.ss('barcodes').contains(x)).firstOrNull case final p?) return p;
    }
    // Etiketa e peshores e gjen produktin me kodin e saj.
    final s = parseScale(code);
    return s == null ? null : products.where((p) => int.tryParse(p.s('scaleCode')) == int.parse(s.scaleCode)).firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p, phone = MediaQuery.sizeOf(context).width < 600;
    first = null;
    final results = c.text.trim().isEmpty ? _start() : _results(c.text.trim());
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 6, 8),
        child: Row(children: [
          Expanded(
            child: TextField(
              key: const ValueKey('f:Kërko ose pyet'), controller: c, focusNode: focus, autofocus: true, autocorrect: false, enableSuggestions: false, style: const TextStyle(fontSize: 17), textInputAction: TextInputAction.search,
              decoration: InputDecoration(hintText: phone ? 'Produkt, klient ose pyetje' : 'Produkt, klient, faqe ose pyetje, p.sh. «sa shita dje»', prefixIcon: Icon(LucideIcons.search, size: 19, color: p.brand)),
              onChanged: (_) => setState(() => open = null),
              onSubmitted: (_) {
                final f = first;
                if (f != null) return f();
                remember();
                // Kodi tjetër i skanerit e zëvendëson këtë.
                c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
                if (!isPhoneOs) focus.requestFocus();
              },
            ),
          ),
          if (isPhoneOs) IcoBtn(LucideIcons.camera, 'Skano me kamerë', () async {
            final code = await scanOne(context);
            if (code != null && mounted) write(code);
          }),
          IcoBtn(LucideIcons.x, 'Mbyll', () => Navigator.pop(context)),
        ]),
      ),
      Flexible(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 16), child: Gap(by: 8, results))),
    ]);
  }

  Widget _line(IconData icon, String title, String? sub, void Function() tap, {Widget? end}) => Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(10), onTap: tap,
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10), child: Row(children: [Icon(icon, size: 19, color: context.p.muted), const SizedBox(width: 12), Expanded(child: two(title, sub)), if (end != null) ...[const SizedBox(width: 10), end]])),
        ),
      );

  List<Widget> _samples(Iterable<Ask> asks) => [Wrap(spacing: 8, runSpacing: 8, children: [for (final a in asks) if (_may(a)) Btn(kAskSamples[a]!, () => write(kAskSamples[a]!), small: true)])];

  List<Widget> _start() => [
        for (final r in recent) _line(LucideIcons.history, r, null, () => write(r)),
        const Muted('Provoni'),
        ..._samples([Ask.sales, Ask.low, Ask.debtors, Ask.till, Ask.expiring, Ask.top]),
        if (_acts.any((a) => session.canAny(a.perms))) Wrap(spacing: 8, runSpacing: 8, children: [for (final a in _acts.take(5)) if (session.canAny(a.perms)) Btn(a.label, () => _do(a), icon: a.icon, small: true)]),
      ];

  void _do(_Act a) {
    // Produkti i ri hapet këtu, pa e lënë faqen.
    a.page == 'products' ? newProduct() : go(a.page, a.what);
  }

  Future<void> newProduct([String? code]) async {
    remember();
    await cats.ready();
    if (!mounted) return;
    await productForm(context, null, cats.list, changed, code: code);
    if (mounted) setState(() {});
  }

  List<Widget> _results(String t) {
    // «i», «e» dhe «të» nuk ndihmojnë te «porosi e re».
    final folded = fold(t), words = [for (final w in folded.split(' ')) if (w.length > 1 && w != 'te' || folded.length < 3) w], code = isCode(t) ? byCode(t) : null;
    if (code != null) return [_product(code)];
    final asked = questions(t), answers = [for (final q in asked) if (_may(q.what)) q];
    bool fits(String label, String also) => words.isNotEmpty && words.every((w) => w.length > 1 && fold(label).split(' ').any((x) => x.startsWith(w)) || w.length > 2 && also.split(' ').any((x) => x.startsWith(w)));
    final acts = [for (final a in _acts) if (session.canAny(a.perms) && fits(a.label, a.words)) a], pages = [for (final n in openPages) if (fits(n.label, _also[n.id] ?? '')) n];
    // Te një pyetje, produktet dalin vetëm kur emri i tyre është shkruar vërtet.
    List<J> named(List<J> rows, {String Function(J)? also}) => asked.isEmpty ? search(nameOf(t), rows, also: also) : [for (final r in rows) if (score(folded, r.s('name')) >= 70) r].take(8).toList();
    final found = named(products, also: (p) => p.ss('barcodes').join(' ')), clients = named(people.list, also: (x) => x.s('phone').replaceAll(RegExp(r'\D'), '')), makers = named(firms.list), number = saleNumber(t);
    final loading = _goods && goods.data == null && goods.error == null;
    final shown = open ?? (acts.isEmpty && pages.isEmpty && answers.isEmpty ? found.firstOrNull?.s('id') : null);

    // «klient» është faqja; «klient i ri» është veprimi.
    final page = pages.where((n) => fold(n.label).split(' ').any((x) => words.any(x.startsWith))).firstOrNull, make = words.any(const {'ri', 're', 'shto', 'prano', 'krijo', 'numero'}.contains);
    if (acts.isNotEmpty && (make || page == null)) {
      first = () => _do(acts.first);
    } else if (pages.isNotEmpty && answers.isEmpty && (found.isEmpty || score(folded, found.first.s('name')) < 80)) {
      first = () => go((page ?? pages.first).id);
    } else if (answers.isEmpty && found.isEmpty && clients.isNotEmpty) {
      first = () => go('customers', 'one', clients.first);
    } else if (answers.isEmpty && found.isEmpty && makers.isNotEmpty) {
      first = () => go('supply', 'one', makers.first);
    }

    final out = [
      for (final q in answers) _answer(q),
      if (asked.isNotEmpty && answers.isEmpty) const Note('Këtë e sheh vetëm kush ka të drejtën për të.'),
      for (final a in acts.take(4)) _line(a.icon, a.label, null, () => _do(a)),
      for (final n in pages.take(4)) _line(n.icon, n.label, 'Hap faqen', () => go(n.id)),
      for (final x in found)
        if (x.s('id') == shown) _product(x)
        else _line(LucideIcons.package, x.s('name'), null, () => setState(() => open = x.s('id')), end: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [Amount(money(x.n('salePrice')), bold: true), Muted('${qty(x.n('qty'))} ${x.s('unit')}')])),
      for (final x in clients) _line(LucideIcons.user, x.s('name'), x.sn('phone') ?? 'Klient', () => go('customers', 'one', x), end: x.n('balance') > 0 ? Pill('Borxh ${money(x.n('balance'))}', Tone.warn) : null),
      for (final x in makers) _line(LucideIcons.truck, x.s('name'), 'Distributor', () => go('supply', 'one', x), end: x.n('debt') > 0 ? Pill('I kemi borxh ${money(x.n('debt'))}', x.n('overdue') > 0 ? Tone.bad : Tone.warn) : null),
      if (number != null && session.canAny(['sales.view', 'pos.sell'])) _sales(number),
    ];
    if (out.isNotEmpty) return out;
    if (loading) return const [Padding(padding: EdgeInsets.all(20), child: Center(child: SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 3))))];
    if (isCode(t)) {
      return [
        Note('Asnjë produkt nuk e ka barkodin $t.'),
        if (session.can('products.manage')) Align(alignment: Alignment.centerLeft, child: Btn('Krijo produkt me këtë barkod', () => newProduct(t), icon: LucideIcons.plus, kind: K.primary)),
      ];
    }
    if (looksAsked(t)) return [const Muted('Këtë pyetje nuk e di ende. Di këto:', small: false), ..._samples(Ask.values)];
    return [Muted('Nuk u gjet asgjë për «$t».', small: false)];
  }

  /* ── Produkti ── */
  Widget _product(J x) {
    final p = context.p, many = session.stores.length > 1;
    return Container(
      key: ValueKey('ask:${x.s('id')}'), padding: const EdgeInsets.all(14), decoration: BoxDecoration(border: Border.all(color: p.line), borderRadius: BorderRadius.circular(12)),
      child: Gap(by: 6, [
        Text(x.s('name'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        Wrap(spacing: 14, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Amount(money(x.n('salePrice')), bold: true, size: 28),
          Text('${qty(x.n('qty'))} ${x.s('unit')} në stok${many ? ', ${store.s('name')}' : ''}', style: TextStyle(color: stockColor(context, x.n('qty')))),
        ]),
        if (session.canAny(['products.cost', 'supply.manage']))
          Fetch('/supply/last/${x.s('id')}', (_, q) => switch (q.row) {
                final r? when r.has('supplier') => Text('Blerja e fundit: ${money(r.n('unitCost'))}, ${r.s('supplier')}, ${fmtDate(r.sn('day'))}'),
                _ => const SizedBox.shrink(),
              }),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (session.can('products.price')) Btn('Ndrysho çmimin', () => priceForm(context, x, changed), small: true),
          if (session.can('stock.adjust')) Btn('Korrigjo stokun', () => adjustStock(context, store.s('id'), x, x.n('qty'), done: changed), small: true),
          if (session.can('supply.manage')) Btn('Porosit', () => readyOrder(context, product: x), small: true),
        ]),
      ]),
    );
  }

  /// Shitja me numër, për kthime. Numrat janë të secilës pikë, prandaj mund të dalin disa.
  Widget _sales(int number) => Fetch('/sales${qs({'storeId': session.storeId, 'q': '#$number', 'from': today(-1090), 'to': today()})}', (_, q) {
        final rows = [for (final r in q.row?.l('rows') ?? const <J>[]) if (r.i('number') == number) r];
        if (rows.isEmpty) return q.data == null && q.error == null ? const SizedBox(height: 40) : Muted('Shitja #$number nuk u gjet.', small: false);
        return Column(children: [for (final r in rows) _line(LucideIcons.receipt, 'Shitja #$number', '${fmtTime(r.sn('soldAt'))}, ${r.s('userName')}${session.stores.length > 1 ? ', ${r.s('store')}' : ''}', () => go('sales', 'one', r), end: Amount(money(r.n('total')), bold: true))]);
      });

  /* ── Përgjigjet ── */
  Widget _answer(Question q) {
    final (:from, :to) = q.period;
    final day = from == to ? fmtDate(from) : '${fmtDate(from)} deri ${fmtDate(to)}', of = J({'from': from, 'to': to}), sid = session.storeId;
    final range = qs({'storeId': sid, 'from': from, 'to': to});
    Widget card(String title, String? sub, String path, List<Widget> Function(Q) body) => Container(
          key: ValueKey('answer:${q.what.name}'), padding: const EdgeInsets.all(14), decoration: BoxDecoration(border: Border.all(color: context.p.brand, width: 1.5), borderRadius: BorderRadius.circular(12)),
          child: Gap(by: 7, [
            Row(children: [Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w600))), if (sub != null) Muted(sub)]),
            Fetch(path, (_, d) => Load(d, () => Gap(by: 7, body(d)))),
          ]),
        );
    Widget big(double v) => Amount(money(v), bold: true, size: 30);
    Widget row(String a, Object b, {String? sub, void Function()? tap}) => InkWell(onTap: tap, child: Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Row(children: [Expanded(child: two(a, sub)), const SizedBox(width: 10), b is Widget ? b : Amount('$b', bold: true)])));
    Widget buttons(List<(String, void Function())> l) => Wrap(spacing: 8, runSpacing: 8, children: [for (final (a, f) in l) Btn(a, f, small: true)]);
    Widget none(String t) => Text(t);
    List<Widget> firsts(List<J> l, Widget Function(J) f, String rest, void Function() all) => [for (final x in l.take(6)) f(x), if (l.length > 6) Muted('dhe ${l.length - 6} të tjera'), buttons([(rest, all)])];
    final report = '/reports/sales$range&group=day', home = '/dashboard${qs({'storeId': sid})}';

    switch (q.what) {
      case Ask.sales:
        // Kush nuk i sheh raportet, merr vetëm shitjet që i lejohen; arkëtari të vetat.
        if (!session.can('reports.view')) {
          final own = !session.can('sales.view');
          return card('${own ? 'Shitjet e mia' : 'Shitjet'} ${q.when}', day, '/sales${qs({'storeId': sid, 'from': from, 'to': to, 'page': 0})}', (d) => [big(d.row!.j('totals').n('total')), Muted('${d.row!.j('totals').i('count')} shitje', small: false), buttons([('Shihi shitjet', () => go('sales', 'period', of))])]);
        }
        return card('Shitjet ${q.when}', day, report, (d) {
          final t = d.row!.j('totals');
          return [big(t.n('revenue')), Muted('${t.i('sales')} shitje${t.has('profit') ? ', fitimi ${money(t.n('profit'))}' : ''}', small: false), buttons([('Raporti', () => go('reports', 'period', of)), if (session.canAny(['sales.view', 'pos.sell'])) ('Shihi shitjet', () => go('sales', 'period', of))])];
        });
      case Ask.profit:
        return card('Fitimi ${q.when}', day, report, (d) {
          final t = d.row!.j('totals');
          return [big(t.n('profit')), Muted('Nga ${money(t.n('revenue'))} shitje, para shpenzimeve', small: false), buttons([('Raporti', () => go('reports', 'period', of)), ('Financat', () => go('finance'))])];
        });
      case Ask.top:
        return card('Më të shiturat, ${q.when}', day, report, (d) {
          final l = d.row!.l('top');
          return l.isEmpty ? [none('Asnjë shitje në këtë kohë.')] : [for (final x in l.take(5)) row(x.s('name'), money(x.n('revenue')), sub: '${qty(x.n('qty'))} ${x.s('unit')}'), buttons([('Raporti', () => go('reports', 'period', of))])];
        });
      case Ask.seller:
        return card('Kush shiti më shumë, ${q.when}', day, report, (d) {
          final l = d.row!.l('cashiers');
          return l.isEmpty ? [none('Asnjë shitje në këtë kohë.')] : [for (final x in l.take(6)) row(x.s('name'), money(x.n('revenue')), sub: '${x.i('sales')} shitje')];
        });
      case Ask.till:
        return card('Në arka tani', null, home, (d) {
          final l = d.row!.l('tills');
          return l.isEmpty ? [none('Asnjë arkë nuk është e hapur.')] : [big(l.fold(0.0, (a, x) => a + x.n('cash'))), for (final x in l) row(x.s('register'), money(x.n('cash')), sub: '${session.stores.length > 1 ? '${x.s('store')}, ' : ''}${x.s('openedBy')}, prej ${fmtTime(x.sn('openedAt'))}'), buttons([('Mbyllja e arkës', () => go('shifts'))])];
        });
      case Ask.shortage:
        return card('Diferencat në arkë, 30 ditët e fundit', null, home, (d) {
          final l = d.row!.l('differences');
          return l.isEmpty ? [none('Asnjë diferencë.')] : [for (final x in l) row(fmtDate(x.sn('closedAt')), Diff(x.nn('difference'), bold: true), sub: '${x.s('register')}, ${x.s('closedBy')}'), buttons([('Mbyllja e arkës', () => go('shifts'))])];
        });
      case Ask.low:
        return card('Afër fundit', null, home, (d) {
          final l = d.row!.l('lowStock');
          if (l.isEmpty) return [none('Të gjitha produktet janë mbi minimumin.')];
          return [
            for (final x in l.take(6)) row(x.s('name'), Pill('${qty(x.n('qty'))} ${x.s('unit')}', x.n('qty') <= 0 ? Tone.bad : Tone.warn), sub: 'minimumi ${qty(x.n('minStock'))}${session.stores.length > 1 && sid.isEmpty ? ', ${x.s('store')}' : ''}'),
            if (l.length > 6) Muted('dhe ${l.length >= 50 ? 'shumë' : l.length - 6} të tjera'),
            buttons([if (session.can('supply.manage')) ('Porosit', () => readyOrder(context)), ('Hap stokun', () => go('stock', 'low'))]),
          ];
        });
      case Ask.expiring:
        return card('Afër skadencës', null, home, (d) {
          final l = d.row!.l('expiring');
          return l.isEmpty ? [none('Asgjë nuk skadon së shpejti.')] : firsts(l, (x) => row(x.s('product'), Pill(fmtDate(x.sn('expiryDate')), x.s('expiryDate').compareTo(today(2)) <= 0 ? Tone.bad : Tone.warn), sub: '${qty(x.n('qty'))} ${x.s('unit')}'), 'Shihi skadencat', () => go('stock', 'exp'));
        });
      case Ask.dead:
        return card('Pa asnjë shitje prej 30 ditësh', null, '/reports/dead-stock${qs({'storeId': sid, 'days': 30})}', (d) =>
            d.list.isEmpty ? [none('Gjithë malli është në lëvizje.')] : firsts(d.list, (x) => row(x.s('name'), '${qty(x.n('qty'))} ${x.s('unit')}', sub: x.has('lastSale') ? 'Shitja e fundit ${fmtDate(x.sn('lastSale'))}' : 'Nuk është shitur asnjëherë'), 'Shihi të gjitha', () => go('reports', 'dead')));
      case Ask.debtors:
        return card('Na kanë borxh', null, '/customers', (d) {
          final l = [for (final x in d.list) if (x.n('balance') > 0) x]..sort((a, b) => b.n('balance').compareTo(a.n('balance')));
          return l.isEmpty ? [none('Askush nuk na ka borxh.')] : [big(euro(l.fold(0, (a, x) => a + cents(x.n('balance'))))), ...firsts(l, (x) => row(x.s('name'), money(x.n('balance')), tap: () => go('customers', 'one', x)), 'Klientët', () => go('customers'))];
        });
      case Ask.owed:
        return card('U kemi borxh distributorëve', null, '/supply/suppliers', (d) {
          final l = [for (final x in d.list) if (x.n('debt') > 0) x]..sort((a, b) => b.n('debt').compareTo(a.n('debt')));
          return l.isEmpty ? [none('Nuk i kemi borxh askujt.')] : [big(euro(l.fold(0, (a, x) => a + cents(x.n('debt'))))), ...firsts(l, (x) => row(x.s('name'), money(x.n('debt')), sub: x.n('overdue') > 0 ? '${money(x.n('overdue'))} me vonesë' : null, tap: () => go('supply', 'one', x)), 'Distributorët', () => go('supply', 'sup'))];
        });
      case Ask.week:
        return card('Për t’u paguar brenda 7 ditësh', null, '/reports/week${qs({'storeId': session.storeId})}', (d) {
          final l = d.row!.l('rows');
          return l.isEmpty ? [none('Asgjë nuk ka afat këtë javë.')] : [big(d.row!.n('total')), ...firsts(l, (x) => row(x.s('name'), money(x.n('amount')), sub: '${x.b('late') ? 'me vonesë, ' : ''}${fmtDate(x.sn('due'))}', tap: () => x.s('kind') == 'supplier' ? go('supply', 'one', x) : go('finance', 'pay', x)), 'Kryefaqja', () => go('home'))];
        });
      case Ask.spent:
        return card('Shpenzimet ${q.when}', day, '/expenses$range', (d) {
          final by = groupBy(d.list, (x) => x.s('category')).entries.map((e) => (e.key, e.value.fold(0, (a, x) => a + cents(x.n('amount'))))).toList()..sort((a, b) => b.$2 - a.$2);
          return by.isEmpty ? [none('Asnjë shpenzim në këtë kohë.')] : [big(euro(by.fold(0, (a, e) => a + e.$2))), for (final (k, v) in by.take(6)) row(k, money(euro(v))), buttons([('Financat', () => go('finance'))])];
        });
    }
  }
}

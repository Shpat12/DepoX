import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/dates.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/session.dart';
import '../core/tax.dart';
import '../ui.dart';
import 'pos.dart' show newId;

/// Çka zgjodhi punëtori për një biznes: faturë tani, fatura e muajit ose profaturë.
typedef Deal = ({J buyer, String doc, String pay, String due, String until, double? given});

/// Zgjedhja e blerësit, me «+ Biznes i ri» gjithmonë te lista: punëtori nuk del nga arka.
class BuyerPick extends StatefulWidget {
  const BuyerPick(this.customers, this.onPick, {super.key, this.create = true});

  /// Biznesin e ri e shton kush shet.
  final bool create;
  final List<J> customers;
  final void Function(J) onPick;
  @override
  State<BuyerPick> createState() => _BuyerPickState();
}

class _BuyerPickState extends State<BuyerPick> with Busy {
  String text = '';
  J? fill; // klienti që ekziston, por i mungojnë të dhënat
  bool form = false;
  final f = {for (final k in ['name', 'taxNumber', 'vatNumber', 'address', 'phone']) k: TextEditingController()};
  final key = newId();

  static bool ready(J c) => c.b('company') && c.has('taxNumber') && c.has('address');

  void open(J? c) => setState(() {
        final s = text.trim(), number = RegExp(r'^[\d ]{5,}$').hasMatch(s);
        fill = c;
        form = true;
        for (final e in f.entries) {
          e.value.text = c?.s(e.key) ?? '';
        }
        // Çka u shkrua te kërkimi nuk shkruhet dy herë.
        if (c == null && s.isNotEmpty) f[number ? 'taxNumber' : 'name']!.text = number ? s.replaceAll(' ', '') : s;
      });

  Future<void> save() async {
    final nui = f['taxNumber']!.text.replaceAll(' ', ''), vat = f['vatNumber']!.text.replaceAll(' ', ''), name = f['name']!.text.trim();
    if (nuiProblem(nui) case final e?) throw Fail('$e.');
    if (vat.isNotEmpty) if (vatProblem(vat) case final e?) throw Fail('$e.');
    final known = widget.customers.where((x) => x.s('taxNumber') == nui && x.s('id') != fill?.s('id')).firstOrNull;
    if (known != null) {
      toast('Ky NUI është i biznesit «${known.s('name')}».');
      if (ready(known)) return widget.onPick(known);
      return open(known);
    }
    // Emri i njëjtë, por pa NUI: ndoshta është i njëjti blerës nga fletorja e borxheve.
    final same = fill != null ? null : widget.customers.where((x) => !x.has('taxNumber') && x.s('name').toLowerCase() == name.toLowerCase()).firstOrNull;
    final of = fill ?? same;
    final body = {'id': key, 'customerId': of?.s('id'), 'name': name, 'taxNumber': nui, 'vatNumber': vat, 'address': f['address']!.text.trim(), 'phone': orNull(f['phone']!)};
    final it = {...?of?.m, 'id': of?.s('id') ?? key, 'name': of?.s('name') ?? name, 'taxNumber': nui, if (vat.isNotEmpty) 'vatNumber': vat, 'address': body['address'], 'phone': body['phone'] ?? of?.sn('phone'), 'company': true};
    // Kush nuk i menaxhon klientët, e shton pa të drejtë borxhi; serveri e bën të njëjtën gjë.
    if (of == null) it.addAll({'balance': 0, 'dueDays': 15, 'creditLimit': session.can('customers.manage') ? null : 0});
    final r = await session.act('Biznes i ri: $name', '/pos/buyers', body, kind: 'buyer', key: key, queued: () {
      if (of == null) lan.own({'k': it});
    });
    if (r == null) return widget.onPick(J(it));
    // Një arkë tjetër e kishte shtuar tashmë: merret ai që ekziston.
    widget.onPick(J({...it, 'id': r['id'], 'name': r['name']}));
  }

  @override
  Widget build(BuildContext context) {
    if (form) {
      return FormBox(submit: 'Ruaj dhe vazhdo', no: 'Mbyll', onSave: save, extra: Btn('Kthehu te lista', () => setState(() => form = false)), children: [
        if (fill != null) Text('Te «${fill!.s('name')}» mungojnë të dhënat për faturë. Shkruhen një herë.'),
        Txt('Emri i biznesit', f['name']!, required: true, auto: fill == null, enabled: fill == null), Half(Txt('NUI / Nr. fiskal', f['taxNumber']!, required: true, plain: true, keyboard: TextInputType.number, enabled: fill?.has('taxNumber') != true)),
        Half(Txt('Nr. i TVSH-së', f['vatNumber']!, plain: true, keyboard: TextInputType.number, hint: 'Nëse ka')), Txt('Adresa', f['address']!, required: true), Txt('Telefoni', f['phone']!, keyboard: TextInputType.phone, hint: 'Nëse ka'),
      ]);
    }
    final s = text.trim().toLowerCase(), plain = s.replaceAll(' ', '');
    final l = [for (final c in widget.customers) if (s.isEmpty || c.s('name').toLowerCase().contains(s) || c.s('phone').contains(s) || plain.isNotEmpty && c.s('taxNumber').contains(plain)) c]..sort((a, b) => a.b('company') == b.b('company') ? a.s('name').compareTo(b.s('name')) : a.b('company') ? -1 : 1);
    return Gap(by: 6, [
      SearchBox('Kërko me emër ose NUI', (v) => setState(() => text = v)),
      for (final c in l.take(6))
        ListTile(
          dense: true, contentPadding: const EdgeInsets.symmetric(horizontal: 8), title: Text(c.s('name')), subtitle: Text(c.has('taxNumber') ? 'NUI ${c.s('taxNumber')}' : 'Pa NUI, plotësohet tani'),
          trailing: c.n('balance') > 0 ? Pill('Borxh ${money(c.n('balance'))}', Tone.warn) : null, onTap: () => ready(c) ? widget.onPick(c) : widget.create ? open(c) : fail(Fail('Te «${c.s('name')}» mungojnë NUI ose adresa. Plotësojini te «Klientët».')),
        ),
      if (l.isEmpty) Muted(s.isEmpty ? 'Ende asnjë biznes.' : 'Asnjë biznes me «${text.trim()}».'),
      if (widget.create) ...[const SizedBox(height: 2), Btn('Biznes i ri', () => open(null), icon: LucideIcons.plus)],
    ]);
  }
}

/// «Faturë për biznes» në arkë. Me shportë bosh ofron blerjen e fundit dhe profaturat e hapura.
class InvoiceBox extends StatefulWidget {
  const InvoiceBox({super.key, required this.onTaken, required this.total, required this.customers, required this.start, required this.onBuyer, required this.onDone, required this.onCart, this.paperReady = false});

  /// Në cent; 0 kur shporta është bosh.
  final int total;
  final List<J> customers;
  final J? start;

  /// Blerësi u zgjodh ose u krijua: arka e ruan te lista e saj.
  final void Function(J) onBuyer;
  final Future<void> Function(Deal deal, bool print) onDone;

  /// Mbush shportën: malli i blerjes së fundit, ose profatura.
  final void Function(J buyer, List<J> items, J? proforma) onCart;
  final bool paperReady;

  /// Malli i paguar më parë u dorëzua.
  final Future<void> Function(J buyer, J sale) onTaken;
  @override
  State<InvoiceBox> createState() => _InvoiceBoxState();
}

class _InvoiceBoxState extends State<InvoiceBox> with Queries, Busy {
  late J? who = widget.start;
  late final info = query();
  String doc = 'invoice';
  late String pay = euro(widget.total) > kCashLimit ? 'card' : 'cash';
  String days = '', valid = '14';
  final given = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final w = who;
    if (w == null) {
      return BuyerPick(widget.customers, (c) {
        widget.onBuyer(c);
        setState(() => who = c);
      });
    }
    info.use('/pos/buyers/${w.s('id')}');
    final d = info.row, sum = euro(widget.total), credit = session.can('pos.credit'), limit = w.nn('creditLimit'), later = doc == 'monthly' || pay == 'later' && doc == 'invoice';
    final over = later && limit != null && cents(w.n('balance')) + widget.total > cents(limit), none = limit == 0;
    final top = Row(children: [Expanded(child: two(w.s('name'), 'NUI ${w.s('taxNumber')}${credit && w.n('balance') > 0 ? ', borxhi ${money(w.n('balance'))}' : ''}')), Btn('Ndërro', () => setState(() => who = null), small: true)]);
    if (widget.total == 0) return Gap([top, _empty(context, w, d)]);

    Widget choice(String label, bool on, void Function()? f) => Expanded(child: Btn(label, f, kind: on ? K.primary : K.plain));
    Widget row(List<Widget> l) => Row(children: [for (final (i, x) in l.indexed) ...[if (i > 0) const SizedBox(width: 8), x]]);
    final due = days.isEmpty ? '${w.has('dueDays') ? w.i('dueDays') : 15}' : days, month = d == null || !d.has('month') ? null : d.j('month');
    Future<void> go(bool print) async {
      if (later && none) throw const Fail('Ky biznes paguan tani. Pagesën më vonë e lejon pronari te «Klientët».');
      if (over) throw Fail('«${w.s('name')}» e kalon limitin e borxhit prej ${money(limit)}.');
      final cash = doc == 'invoice' && pay == 'cash', gave = cash ? parseNum(given.text) : null;
      if (gave != null && cents(gave) < widget.total) throw const Fail('Shuma e dhënë është më e vogël se totali.');
      if (gave != null && gave > sum + 500) throw const Fail('Shuma që dha klienti duket gabim. Mos skanuat një produkt në këtë fushë?');
      await widget.onDone((buyer: w, doc: doc, pay: later ? 'credit' : pay, due: today(int.parse(due)), until: today(int.parse(valid)), given: gave), print);
    }

    final paper = doc == 'monthly' || widget.paperReady;
    return FormBox(
      submit: switch (doc) { 'monthly' => 'Shto dhe printo', 'proforma' => paper ? 'Ruaj dhe printo' : 'Ruaj profaturën', _ => paper ? 'Lësho dhe printo' : 'Lësho faturën' }, onSave: () => go(paper),
      other: paper ? (doc == 'monthly' ? 'Vetëm shto' : doc == 'proforma' ? 'Vetëm ruaj' : 'Vetëm lësho', () => go(false)) : null,
      children: [
        EnterKey(child: top),
        if (d?.sn('problem') case final p? when doc != 'proforma') Note(p, bad: true),
        row([choice('Faturë', doc == 'invoice', () => setState(() => doc = 'invoice')), choice('E muajit', doc == 'monthly', credit ? () => setState(() => doc = 'monthly') : null), choice('Profaturë', doc == 'proforma', () => setState(() => doc = 'proforma'))]),
        if (doc == 'invoice') ...[
          Labeled('Si paguan?', row([choice('Cash', pay == 'cash', sum > kCashLimit ? null : () => setState(() => pay = 'cash')), choice('Kartelë', pay == 'card', () => setState(() => pay = 'card')), choice('Më vonë', pay == 'later', credit && !none ? () => setState(() => pay = 'later') : null)])),
          if (sum > kCashLimit) const Muted(kCashRule),
          if (pay == 'cash') ...[
            Txt('Klienti dha', given, number: true, placeholder: money(sum), hint: 'Lëreni bosh nëse dha shumën e saktë', onChanged: (_) => setState(() {})),
            if (parseNum(given.text) case final g? when cents(g) > widget.total) PL([('Kusuri', money(euro(cents(g) - widget.total)), 2)]),
          ],
          if (pay == 'card') const Muted('Kryeni pagesën në terminalin e bankës, pastaj lëshoni faturën.'),
          if (pay == 'later') Sel('Paguhet brenda', due, [for (final n in {'7', '15', '30', '60', due}.toList()..sort((a, b) => int.parse(a) - int.parse(b))) (n, '$n ditësh, deri më ${fmtDate(today(int.parse(n)))}')], (v) => setState(() => days = v)),
          if (credit && none) const Muted('Ky biznes paguan tani. Pagesën më vonë e lejon pronari te «Klientët», me një limit borxhi.'),
          const Muted('Fatura del në vend të kuponit fiskal.'),
        ] else if (doc == 'monthly') ...[
          if (d == null) const Text('Pa internet: shtohet te fatura e këtij muaji.')
          else Text('${month == null ? 'Blerja e parë e këtij muaji' : 'Ky muaj deri tani: ${money(month.n('total'))}, ${month.i('count')} blerje'}. Me këtë bëhet ${money(euro(cents(month?.n('total') ?? 0) + widget.total))}.'),
          const Muted('Tani del fletëdërgesa. Fatura lëshohet një herë, në fund të muajit, te «Klientët».'),
        ] else ...[
          Sel('Çmimet vlejnë', valid, [for (final n in const ['7', '14', '30']) (n, '$n ditë, deri më ${fmtDate(today(int.parse(n)))}')], (v) => setState(() => valid = v)),
          const Muted('Nuk është shitje: stoku, paratë dhe borxhi nuk ndryshojnë. Kur vjen blerësi, hapet nga ky buton dhe bëhet faturë.'),
        ],
        if (later && none) const Note('Ky biznes paguan tani. Pagesën më vonë e lejon pronari te «Klientët», me një limit borxhi.', bad: true)
        else if (over) Note('Me këtë kalon limitin e borxhit prej ${money(limit)}.', bad: true),
      ],
    );
  }

  Widget _empty(BuildContext context, J w, J? d) {
    if (d == null) return info.error == null ? const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())) : const Note('Pa internet blerja e fundit nuk shihet. Skanoni produktet, pastaj shtypni përsëri «Faturë për biznes».');
    final last = d.has('last') ? d.j('last') : null, forms = d.l('proformas'), goods = d.l('goods');
    return Gap([
      for (final g in goods)
        Note('Ka për të marrë mallin e paguar, fatura ${g.s('invoice')}: ${g.l('items').map((i) => '${qty(i.n('qty'))} ${i.s('unit')} ${i.s('name')}').join(', ')}.',
            trailing: Btn('Malli u mor', () => run(() async {
                  await widget.onTaken(w, g);
                  info.reload();
                }), small: true, busy: busy)),
      if (last != null) Btn('Përsërite blerjen e fundit (${fmtDate(last.s('soldAt'))}, ${last.l('items').length} ${last.l('items').length == 1 ? 'produkt' : 'produkte'})', () => widget.onCart(w, last.l('items'), null)),
      for (final p in forms) Btn('Hap profaturën ${p.s('number')}, ${money(p.n('total'))}', () => widget.onCart(w, p.l('items'), p)),
      if (last == null && forms.isEmpty && goods.isEmpty) const Muted('Skanoni produktet, pastaj shtypni përsëri «Faturë për biznes».', small: false) else const Muted('Produktet hyjnë në shportë dhe mund të ndryshohen para pagesës.'),
    ]);
  }
}

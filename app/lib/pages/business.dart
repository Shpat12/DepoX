import 'dart:io';
import 'dart:typed_data';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/api.dart';
import '../core/dates.dart';
import '../core/json.dart';
import '../core/message.dart';
import '../core/money.dart';
import '../core/papers.dart';
import '../core/session.dart';
import '../core/tax.dart';
import '../files.dart';
import '../main.dart';
import '../shell.dart';
import '../ui.dart';
import 'customers.dart' show payDebt;
import 'hours.dart' show monthName;
import 'pos.dart' show newId;
import 'sales.dart' show TillField, TillRef;

/* ── Dokumenti: printo, ruaj, dërgo ── */
/// Dritarja e ndarjes së sistemit me PDF-në; provat e zëvendësojnë.
Future<void> Function(BuildContext context, String name, Uint8List pdf) shareFile = _shareFile;
Future<void> _shareFile(BuildContext context, String name, Uint8List pdf) async {
  final box = context.findRenderObject() as RenderBox?, f = File('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}$name');
  await f.writeAsBytes(pdf);
  await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: 'application/pdf')], sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size));
}

Future<J> loadInvoice(String id) async => J.of(await api.call('/invoices/$id'));

/// Fatura, nota e kreditit ose profatura në ekran, me çka mund të bëhet me të.
Future<void> showDoc(BuildContext context, String path) => modal<void>(context, 'Dokumenti', wide: true, (m) => Fetch(path, (context, q) => Load(q, () => DocView(q.row!))));

class DocView extends StatefulWidget {
  const DocView(this.row, {super.key});
  final J row;
  @override
  State<DocView> createState() => _DocViewState();
}

class _DocViewState extends State<DocView> with Busy {
  J get d => widget.row.j('doc');
  bool get invoice => d.s('kind') != 'proforma';
  Future<Uint8List> pdf() => printer.docPdf(d, session.businessId);

  @override
  Widget build(BuildContext context) {
    final buyer = d.j('buyer'), mail = widget.row.sn('email');
    return Gap([
      Text(docTitle(d), style: Theme.of(context).textTheme.titleMedium),
      two('${d.s('number')}, ${fmtDate(d.s('issued'))}', '${buyer.s('name')}, NUI ${buyer.s('taxNumber')}${buyer.has('vatNumber') ? ', TVSH ${buyer.s('vatNumber')}' : ''}'),
      if (d.has('reference')) Muted('Korrigjon faturën ${d.j('reference').s('number')}. Arsyeja: ${d.s('reason')}', small: false),
      if (d.has('due')) Muted('Paguhet deri më ${fmtDate(d.s('due'))}.', small: false),
      if (d.has('until')) Muted('Vlen deri më ${fmtDate(d.s('until'))}. Nuk është faturë tatimore.', small: false),
      Tbl<J>(d.l('lines'), [
        Col('Malli', (l) => two(l.s('name'), l.has('delivery') ? '${l.s('delivery')}, ${fmtDate(l.sn('day'))}' : null)), Col('Sasia', (l) => '${qty(l.n('qty'))} ${l.s('unit')}', right: true),
        Col('Pa TVSH', (l) => money(l.n('net')), right: true, hide: true), Col('TVSH', (l) => '${qty(l.n('vatRate'))}%', right: true, hide: true), Col('Vlera', (l) => money(l.n('total')), right: true),
      ]),
      PL([if (d.b('vatRegistered')) ...[('Pa TVSH', money(d.n('net')), 0), ('TVSH', money(d.n('vat')), 0)], ('Totali', money(d.n('total')), 2)]),
      Wrap(alignment: WrapAlignment.end, spacing: 9, runSpacing: 9, children: [
        Btn('Ruaj PDF', () => run(() async => saveDoc(docFile(d), await pdf())), icon: LucideIcons.download, busy: busy),
        if (!Platform.isLinux) Btn('Dërgo', () => run(() async {
              final b = await pdf();
              if (context.mounted) await shareFile(context, docFile(d), b);
            }), icon: LucideIcons.send, busy: busy),
        if (invoice && mail != null && session.can('customers.manage') && session.me.b('mailReady'))
          Btn('Dërgo me email', () => run(() async {
                await api.upload('/invoices/${widget.row.s('id')}/email', docFile(d), await pdf());
                toast('U dërgua te $mail.');
              }), icon: LucideIcons.mail, busy: busy),
        Btn('Printo A4', () => run(() => printer.printDoc(d, session.businessId)), icon: LucideIcons.printer, kind: K.primary, busy: busy),
      ]),
      if (invoice) const Muted('PDF-ja është kopje: origjinali jepet në letër, derisa të sqarohet nënshkrimi elektronik (ligji 05/L-037, neni 50).'),
    ]);
  }
}

/* ── Lista e bizneseve ── */
class Firms extends StatelessWidget {
  const Firms(this.q, this.text, {super.key});
  final Q q;
  final String text;
  @override
  Widget build(BuildContext context) => Load(q, () {
        final all = q.list.where((c) => c.b('company')).toList(), s = text.trim().toLowerCase();
        double sum(String k) => euro(all.fold(0, (a, c) => a + cents(c.n(k))));
        // Të vonuarit të parët, pastaj ata që presin faturën, pastaj borxhi.
        int rank(J c) => c.n('late') > 0 ? 0 : c.n('waiting') > 0 ? 1 : c.n('balance') > 0 ? 2 : 3;
        final rows = [for (final c in all) if (s.isEmpty || c.s('name').toLowerCase().contains(s) || c.s('phone').contains(s) || c.s('taxNumber').contains(s.replaceAll(' ', ''))) c]..sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : a.s('name').compareTo(b.s('name')));
        return Gap(by: 14, [
          Stats([Stat('Presin pagesë', money(sum('open'))), Stat('Në vonesë', money(sum('late')), bad: sum('late') > 0), if (sum('waiting') > 0) Stat('Presin faturën', money(sum('waiting')))]),
          if (sum('waiting') > 0) Align(alignment: Alignment.centerLeft, child: Btn('Faturat e muajit', () => monthly(context, q.reload), icon: LucideIcons.fileText, small: true)),
          Panel(flush: true, child: Tbl<J>(rows, [
            Col('Biznesi', (c) => two(c.s('name'), 'NUI ${c.sn('taxNumber') ?? 'mungon'}${c.i('unpaid') > 0 ? ', ${c.i('unpaid')} ${c.i('unpaid') == 1 ? 'faturë e papaguar' : 'fatura të papaguara'}' : ''}')),
            Col('Gjendja', (c) => c.n('late') > 0 ? Pill('Vonë ${daysLate(c.s('since'))} ditë', Tone.bad) : c.n('waiting') > 0 ? const Pill('Pret faturën', Tone.warn) : c.n('balance') > 0 ? const Pill('Pret pagesën', Tone.warn) : const Pill('Pa borxh', Tone.good)),
            Col('Borxhi', (c) => Amount(money(c.n('balance')), bold: true), right: true),
          ], onRow: (c) => firmCard(context, c, q.reload), empty: s.isEmpty ? 'Asnjë biznes. Shtojeni këtu, ose direkt në arkë te «Faturë për biznes».' : 'Asnjë biznes me këtë emër ose NUI.')),
        ]);
      });
}

int daysLate(String since) => DateTime.parse(today()).difference(DateTime.parse(since)).inDays;

/// Të dhënat e biznesit. [nui], [name]: çka u shkrua te kërkimi.
void firmForm(BuildContext context, J? c, List<J> all, void Function() done) {
  final f = {for (final k in ['name', 'taxNumber', 'vatNumber', 'address', 'phone', 'email', 'note']) k: ctl(c?.s(k))}, limit = ctl(numText(c?.nn('creditLimit'))), days = ctl(c == null ? '15' : '${c.i('dueDays')}'), key = newId();
  modal<void>(context, c?.s('name') ?? 'Biznes i ri', (m) => FormBox(onSave: () async {
        final nui = f['taxNumber']!.text.replaceAll(' ', ''), vat = f['vatNumber']!.text.replaceAll(' ', '');
        if (nuiProblem(nui) case final e?) throw Fail('$e.');
        if (vat.isNotEmpty) if (vatProblem(vat) case final e?) throw Fail('$e.');
        if (all.where((x) => x.s('id') != c?.s('id') && x.s('taxNumber') == nui).firstOrNull case final x?) throw Fail('Biznesi «${x.s('name')}» e ka tashmë këtë NUI.');
        final body = {for (final e in f.entries) e.key: e.value.text.trim(), 'taxNumber': nui, 'vatNumber': vat, 'creditLimit': parseNum(limit.text), 'dueDays': (parseNum(days.text) ?? 15).toInt(), 'company': true, 'id': c == null ? key : null};
        if (c == null) {
          toast(said(await session.act('Biznes i ri: ${body['name']}', '/customers', body, kind: 'new', key: key, queued: () => lan.own({'k': {...body, 'balance': 0}})), 'U ruajt.'));
        } else {
          await api.call('/customers/${c.s('id')}', method: 'PUT', body: body);
          toast('U ruajt.');
        }
        if (m.mounted) Navigator.pop(m);
        done();
      }, extra: c == null ? null : Btn('Fshi', () async {
        if (await ask(m, 'Fshi «${c.s('name')}»', text: 'Biznesi hiqet nga lista. Faturat dhe historia ruhen.', submit: 'Fshi', onOk: (_) => api.call('/customers/${c.s('id')}', method: 'DELETE')) && m.mounted) {
          Navigator.pop(m);
          done();
        }
      }, kind: K.danger), children: [
        Txt('Emri i biznesit', f['name']!, required: true, auto: true), Half(Txt('NUI / Nr. fiskal', f['taxNumber']!, required: true, plain: true, keyboard: TextInputType.number)), Half(Txt('Nr. i TVSH-së', f['vatNumber']!, plain: true, keyboard: TextInputType.number, hint: 'Nëse ka')),
        Txt('Adresa', f['address']!, required: true), Half(Txt('Telefoni', f['phone']!, keyboard: TextInputType.phone)), Half(Txt('Email', f['email']!, plain: true)),
        Half(Txt('Limiti i borxhit', limit, number: true, hint: 'Bosh = pa limit, 0 = paguan tani')), Half(Txt('Afati i pagesës (ditë)', days, number: true, required: true, dec: 0, most: 180)), Txt('Shënim', f['note']!),
      ]));
}

/* ── Kartela ── */
void firmCard(BuildContext context, J row, void Function() changed) => modal<void>(context, row.s('name'), wide: true, (m) => Fetch('/customers/${row.s('id')}', (context, d) => Load(d, () => FirmView(d.row!, () {
      d.reload();
      changed();
    }))));

class FirmView extends StatefulWidget {
  const FirmView(this.c, this.reload, {super.key});
  final J c;
  final void Function() reload;
  @override
  State<FirmView> createState() => _FirmViewState();
}

class _FirmViewState extends State<FirmView> {
  String tab = 'inv';
  J get c => widget.c;

  @override
  Widget build(BuildContext context) {
    final docs = c.l('invoices'), open = [for (final i in docs) if (i.n('open') > 0) i], late = [for (final i in open) if (i.b('late')) i], wait = c.l('waiting'), goods = c.l('deliveries'), forms = c.l('proformas');
    final owed = euro(late.fold(0, (a, i) => a + cents(i.n('open')))), oldest = late.map((i) => daysLate(i.s('dueDate'))).fold(0, (a, b) => a > b ? a : b);
    return Gap([
      Muted([if (c.has('taxNumber')) 'NUI ${c.s('taxNumber')}', if (c.has('vatNumber')) 'TVSH ${c.s('vatNumber')}', if (c.has('address')) c.s('address'), if (c.has('phone')) c.s('phone'), 'afati ${c.i('dueDays')} ditë'].join(', '), small: false),
      if (c.sn('problem') case final p?) Note('Fatura nuk mund të lëshohet. $p', bad: true),
      Stats([Stat('Blerë këtë vit', money(c.n('year'))), Stat('Borxhi', money(c.n('balance')), sub: c.has('creditLimit') ? 'Limiti ${money(c.n('creditLimit'))}' : null), Stat('Në vonesë', money(owed), bad: owed > 0)]),
      if (oldest > 180) const Muted('Një faturë pret mbi 6 muaj. Pyetni kontabilistin: TVSH-ja e borxhit të keq mund të zbritet, me kushte (ligji 05/L-037, neni 43).', small: false),
      for (final w in wait) Note('${w.b('monthly') ? 'Fatura e muajit ${monthName(w.s('month'))}' : 'Presin faturën'}: ${money(w.n('total'))}, ${w.i('count')} blerje. Afati i ligjit është ${fmtDate(w.s('until'))}.', bad: w.b('late'), trailing: Btn('Lësho faturën', () => issueMonth(context, w, widget.reload), small: true)),
      Wrap(spacing: 9, runSpacing: 9, children: [
        if (c.n('balance') > 0) Btn('Regjistro pagesën', () => payDebt(context, c, widget.reload), kind: K.primary),
        if (c.n('balance') > 0) Btn('Kujto borxhin', () => remind(open, late), icon: LucideIcons.send),
        if (session.can('pos.sell')) Btn('Përsërite blerjen e fundit', () {
          Navigator.pop(context);
          goTo('pos', 'repeat', c);
        }),
        Btn('Ndrysho të dhënat', () => firmForm(context, c, const [], widget.reload)),
      ]),
      if (c.sn('remindedAt') case final t?) Muted('Kujtesa e fundit: ${fmtTime(t)}'),
      Seg(tab, [('inv', 'Faturat (${docs.length})'), if (goods.isNotEmpty) ('del', 'Malli i dhënë (${goods.length})'), if (forms.isNotEmpty) ('pro', 'Profaturat (${forms.length})'), ('all', 'Veprimet')], (v) => setState(() => tab = v)),
      if (tab == 'inv')
        Tbl<J>(docs, [
          Col('Numri', (i) => two(i.s('number'), i.s('kind') == 'credit' ? 'Notë krediti për ${i.s('reference')}' : i.has('month') ? 'Fatura e muajit ${monthName(i.s('month'))}' : null)),
          Col('Data', (i) => two(fmtDate(i.s('issuedAt')), i.has('dueDate') ? 'afati ${fmtDate(i.s('dueDate'))}' : null), hide: true),
          Col('Gjendja', (i) => i.s('kind') == 'credit' ? const Pill('Notë krediti') : i.n('open') <= 0 ? const Pill('Paguar', Tone.good) : i.b('late') ? Pill('Vonë ${daysLate(i.s('dueDate'))} ditë', Tone.bad) : const Pill('Pret pagesën', Tone.warn)),
          Col('Vlera', (i) => two(money(i.n('total')), i.n('open') > 0 && cents(i.n('open')) != cents(i.n('total')) ? 'mbetur ${money(i.n('open'))}' : null), right: true),
        ], onRow: (i) => showDoc(context, '/invoices/${i.s('id')}'), empty: 'Asnjë faturë.')
      else if (tab == 'del')
        Tbl<J>(goods, [
          Col('Nr.', (s) => two(s.sn('deliveryNo') ?? '#${s.i('number')}', fmtDate(s.s('soldAt')))), Col('Gjendja', (s) => s.b('goodsWaiting') ? const Pill('Pa u marrë', Tone.warn) : const Pill('Pret faturën', Tone.warn)), Col('Vlera', (s) => money(s.n('total')), right: true),
        ], onRow: session.can('sales.view') ? (s) => showDelivery(context, s.s('id'), widget.reload) : null)
      else if (tab == 'pro')
        Tbl<J>(forms, [
          Col('Numri', (p) => two(p.s('number'), 'vlen deri ${fmtDate(p.s('validUntil'))}')), Col('Gjendja', (p) => _state(p)), Col('Vlera', (p) => money(p.n('total')), right: true),
        ], onRow: (p) => proformaCard(context, p, c, widget.reload))
      else
        Tbl<J>(c.l('ledger'), [Col('Koha', (l) => fmtTime(l.sn('createdAt'))), Col('Veprimi', (l) => two(_types[l.s('type')] ?? l.s('type'), l.sn('note'))), Col('Kush', (l) => l.s('userName'), hide: true), Col('Shuma', (l) => Diff(l.n('amount')), right: true)], empty: 'Asnjë veprim.'),
    ]);
  }

  static const _types = {'sale': 'Blerje', 'void': 'Anulim', 'return': 'Kthim malli', 'payment': 'Pagesë', 'opening': 'Borxh i mëparshëm'};
  static bool _over(J p) => p.s('validUntil').compareTo(today()) < 0;
  static Widget _state(J p) => p.has('saleId') ? const Pill('U bë faturë', Tone.good) : p.has('cancelledAt') ? const Pill('Anuluar') : _over(p) ? const Pill('Ka skaduar') : const Pill('E hapur', Tone.warn);

  void remind(List<J> open, List<J> late) {
    final l = late.isNotEmpty ? late : open, bank = session.business;
    final text = l.isEmpty
        ? 'borxhi juaj është ${money(c.n('balance'))}.'
        : 'presim pagesën për ${l.length == 1 ? 'faturën' : 'faturat'}:\n${l.map((i) => '- ${i.s('number')}, afati ${fmtDate(i.s('dueDate'))}: ${money(i.n('open'))}').join('\n')}${l.length > 1 ? '\nGjithsej ${money(euro(l.fold(0, (a, i) => a + cents(i.n('open')))))}.' : ''}';
    writeMessage(context, 'Kujtesë për ${c.s('name')}', phone: c.sn('phone'), text: 'Përshëndetje, nga ${bank.s('name')}: $text${bank.has('bankAccount') ? '\n${bank.sn('bankName') ?? 'Banka'}, llogaria ${bank.s('bankAccount')}' : ''}\nFaleminderit.', opened: () async {
      try {
        await session.act('Kujtesë për ${c.s('name')}', '/customers/${c.s('id')}/reminded', {});
        widget.reload();
      } catch (e) {
        fail(e);
      }
    });
  }
}

/* ── Fletëdërgesa ── */
void showDelivery(BuildContext context, String sale, void Function() changed) => modal<void>(context, 'Malli i dhënë', wide: true, (m) => Fetch('/sales/$sale', (context, d) => Load(d, () {
      final s = d.row!, waits = s.b('goodsWaiting');
      return Gap([
        two('${s.sn('deliveryNo') ?? 'Shitja #${s.i('number')}'}, ${fmtTime(s.sn('soldAt'))}', s.sn('customer')),
        if (waits) const Note('Fatura është lëshuar, por malli nuk është marrë ende. Ai është zbritur nga stoku dhe duhet të rrijë i ndarë.'),
        Tbl<J>(s.l('items'), [Col('Malli', (i) => i.s('name')), Col('Sasia', (i) => '${qty(i.n('qty'))} ${i.s('unit')}', right: true)]),
        Align(alignment: Alignment.centerRight, child: Wrap(spacing: 9, runSpacing: 9, children: [
          if (s.has('deliveryNo')) Btn('Printo fletëdërgesën', () => printDelivery(s).catchError(fail), icon: LucideIcons.printer),
          if (waits && session.can('pos.sell')) Btn('Malli u mor', () async {
            try {
              final r = J.of(await api.call('/sales/$sale/taken', body: {}, key: newId()));
              toast('U shënua. Fletëdërgesa ${r.s('deliveryNo')}.');
              d.reload();
              changed();
              await printDelivery(J({...s.m, 'deliveryNo': r.s('deliveryNo')}));
            } catch (e) {
              fail(e);
            }
          }, kind: K.primary),
        ])),
      ]);
    })));

/// [buyer] vjen nga arka; te «Shitjet» emri mjafton.
Future<void> printDelivery(J sale, [J? buyer]) => printer.printDelivery(sale, session.business, buyer ?? J({'name': sale.s('customer')}));

/* ── Fatura e muajit ── */
Future<void> issueMonth(BuildContext context, J w, void Function() done) async {
  if (w.sn('problem') case final p?) return fail(Fail(p));
  if (!await sure(context, [if (!w.b('ready') && w.b('monthly')) 'Muaji nuk ka mbaruar. Çka merret pas kësaj hyn te një faturë tjetër.'], submit: 'Po, lëshoje tani')) return;
  try {
    final r = J.of(await api.call('/invoices/monthly', body: {'customerId': w.s('id'), 'month': w.s('month')}, key: newId()));
    toast('Fatura ${r.s('number')} u lëshua.');
    done();
    if (context.mounted) await showDoc(context, '/invoices/${r.s('id')}');
  } catch (e) {
    fail(e);
  }
}

void monthly(BuildContext context, void Function() done) => modal<void>(context, 'Presin faturën', wide: true, (m) => Fetch('/invoices/waiting', (context, q) => Load(q, () {
      final l = q.list, good = [for (final w in l) if (!w.has('problem') && (w.b('ready') || !w.b('monthly'))) w];
      void again() {
        q.reload();
        done();
      }

      return Gap([
        const Muted('Ligji kërkon që fatura të lëshohet para datës 15 të muajit tjetër.', small: false),
        Tbl<J>(l, [
          Col('Biznesi', (w) => two(w.s('name'), '${monthName(w.s('month'))}, ${w.i('count')} blerje')),
          Col('Afati', (w) => w.has('problem') ? Pill(w.s('problem').contains('Cilësimet') ? 'Mungojnë të dhënat e marketit' : 'Mungojnë të dhënat', Tone.bad) : Pill('deri ${fmtDate(w.s('until'))}', w.b('late') ? Tone.bad : Tone.warn), hide: true),
          Col('Vlera', (w) => money(w.n('total')), right: true), Col('', (w) => Btn('Lësho', () => issueMonth(context, w, again), small: true), right: true, w: 92),
        ], empty: 'Asnjë biznes nuk pret faturë.'),
        for (final p in {for (final w in l) ?w.sn('problem')}) Note(p, bad: true),
        if (good.length > 1) Align(alignment: Alignment.centerRight, child: _AllMonths(good, again)),
      ]);
    })));

class _AllMonths extends StatefulWidget {
  const _AllMonths(this.list, this.done);
  final List<J> list;
  final void Function() done;
  @override
  State<_AllMonths> createState() => _AllMonthsState();
}

class _AllMonthsState extends State<_AllMonths> with Busy {
  @override
  Widget build(BuildContext context) => Btn('Lësho të gjitha (${widget.list.length})', () => run(() async {
        var n = 0;
        try {
          for (final w in widget.list) {
            await api.call('/invoices/monthly', body: {'customerId': w.s('id'), 'month': w.s('month')}, key: newId());
            n++;
          }
        } finally {
          if (n > 0) toast('U lëshuan $n fatura.');
          widget.done();
        }
      }), kind: K.primary, busy: busy);
}

/* ── Profatura ── */
void proformaCard(BuildContext context, J p, J firm, void Function() changed) => modal<void>(context, 'Profatura ${p.s('number')}', wide: true, (m) => Fetch('/proformas/${p.s('id')}', (context, q) => Load(q, () {
      final x = q.row!, open = !x.has('saleId') && !x.has('cancelledAt');
      return Gap([
        DocView(x),
        if (open) Wrap(alignment: WrapAlignment.end, spacing: 9, runSpacing: 9, children: [
          Btn('Anulo profaturën', () async {
            if (!await ask(m, 'Anulo profaturën ${x.s('number')}', submit: 'Anulo profaturën', onOk: (_) => api.call('/proformas/${x.s('id')}/cancel', method: 'POST'))) return;
            if (m.mounted) Navigator.pop(m);
            changed();
          }, kind: K.danger),
          if (session.can('pos.sell') && session.can('customers.manage')) Btn('Erdhi pagesa', () => _paid(context, x, firm, () {
                if (m.mounted) Navigator.pop(m);
                changed();
              })),
          if (session.can('pos.sell')) Btn('Bëje faturë në arkë', () {
            Navigator.of(context).popUntil((r) => r.isFirst);
            goTo('pos', 'proforma', J({...firm.m, 'proforma': x.m}));
          }, kind: K.primary),
        ]),
      ]);
    })));

/// Paratë para mallit: ligji kërkon faturë atë ditë.
void _paid(BuildContext context, J p, J firm, void Function() done) {
  final sum = ctl(numText(p.n('total'))), reg = TillRef(), sale = newId(), key = newId();
  var method = 'bank';
  modal<void>(context, 'Erdhi pagesa për ${p.s('number')}', (m) => Live(builder: (_, set) {
        final n = parseNum(sum.text) ?? 0, left = euro(cents(p.n('total')) - cents(n));
        return FormBox(submit: 'Lësho faturën', onSave: () async {
          if (n <= 0 || cents(n) > cents(p.n('total'))) throw Fail('Shuma duhet të jetë deri në ${money(p.n('total'))}.');
          final r = J.of(await api.call('/proformas/${p.s('id')}/paid', body: {'saleId': sale, 'registerId': reg.id, 'amount': n, 'method': method}, key: key));
          toast('Fatura ${r.j('invoice').s('number')} u lëshua.');
          if (m.mounted) Navigator.pop(m);
          done();
          if (context.mounted) await showDoc(context, '/invoices/${r.j('invoice').s('id')}');
        }, children: [
          const Text('Kur paratë vijnë para mallit, ligji kërkon faturë atë ditë. Fatura lëshohet për tërë shumën, malli zbritet nga stoku dhe shënohet «Pa u marrë».'),
          Half(Txt('Sa erdhi', sum, number: true, required: true, auto: true, onChanged: (_) => set(() {}))), Half(Sel('Mënyra', method, const [('bank', 'Bankë'), ('card', 'Kartelë')], (v) => set(() => method = v))),
          TillField(p.s('storeId'), reg),
          if (left > 0 && n > 0) Muted('Pjesa tjetër, ${money(left)}, mbetet borxh me afat ${firm.i('dueDays')} ditë.', small: false),
        ]);
      }));
}

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/dates.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/print.dart';
import '../core/session.dart';
import '../main.dart';
import '../theme.dart';
import '../ui.dart';
import 'pos.dart' show newId;

Widget _status(J r) => r.s('status') == 'voided' ? const Pill('Anuluar', Tone.bad) : r.n('returned') > 0 ? Pill(r.n('returned') >= r.n('total') ? 'Kthyer' : 'Kthyer pjesërisht', Tone.warn) : const Pill('Në rregull', Tone.good);

class SalesPage extends StatefulWidget {
  const SalesPage({super.key});
  @override
  State<SalesPage> createState() => _SalesPageState();
}

class _SalesPageState extends State<SalesPage> with Queries {
  Period p = (from: today(), to: today());
  String text = '', status = '', method = '', user = '', fromHour = '0', toHour = '24';
  int at = 0;
  late final q = query(), names = query();
  void set(void Function() f) => setState(() {
        f();
        at = 0;
      });

  @override
  Widget build(BuildContext context) {
    q.use('/sales${qs({'storeId': session.storeId, 'from': p.from, 'to': p.to, 'q': text.trim(), 'status': status, 'method': method, 'userId': user, 'fromHour': fromHour == '0' ? '' : fromHour, 'toHour': toHour == '24' ? '' : toHour, 'page': at})}');
    names.use(session.can('sales.view') ? '/staff/names' : null);
    final t = q.row?.j('totals'), rows = q.row?.l('rows') ?? const [];
    return PageBody(title: 'Historia e shitjeve', sub: t == null ? null : '${t.i('count')} shitje, ${money(t.n('total'))}', onRefresh: q.reload, children: [
      PeriodPicker(p, (v) => set(() => p = v)),
      Filters([
        SearchBox('Nr. i shitjes ose produkti', (v) => set(() => text = v)),
        Sel('Statusi', status, const [('', 'Çdo status'), ('completed', 'Të kryera'), ('voided', 'Të anuluara'), ('returned', 'Me kthime')], (v) => set(() => status = v), bare: true),
        Sel('Pagesa', method, const [('', 'Çdo pagesë'), ('cash', 'Cash'), ('card', 'Kartelë'), ('credit', 'Borxh')], (v) => set(() => method = v), bare: true),
        Sel('Nga ora', fromHour, [('0', 'Nga çdo orë'), for (var h = 1; h < 24; h++) ('$h', 'Nga ora $h:00')], (v) => set(() {
              fromHour = v;
              if (int.parse(toHour) <= int.parse(v)) toHour = '24';
            }), bare: true),
        Sel('Deri në orën', toHour, [for (var h = int.parse(fromHour) + 1; h < 24; h++) ('$h', 'Deri në $h:00'), ('24', 'Deri në fund')], (v) => set(() => toHour = v), bare: true),
        if (names.data != null) Sel('Punëtori', user, [('', 'Çdo punëtor'), for (final n in names.list) (n.s('id'), n.s('name'))], (v) => set(() => user = v), bare: true),
      ]),
      Load(q, () => Gap([
            Panel(flush: true, child: Tbl<J>(rows, [
              Col('Nr.', (r) => '#${r.i('number')}', w: 82), Col('Koha', (r) => fmtTime(r.sn('soldAt'))), Col('Punëtori', (r) => two(r.s('userName'), session.stores.length > 1 && session.storeId.isEmpty ? r.s('store') : null), hide: true),
              Col('Pagesa', (r) => two(r.s('methods').split(',').where((m) => m.isNotEmpty).map((m) => kMethods[m]).join(' + '), r.sn('customer')), hide: true),
              Col('Statusi', (r) => Wrap(spacing: 5, runSpacing: 4, children: [_status(r), if (r.b('offline')) const Pill('Offline')])), Col('Totali', (r) => money(r.n('total')), right: true),
            ], onRow: open, empty: 'Asnjë shitje për këto filtra.')),
            if (at > 0 || rows.length == 100) Wrap(spacing: 8, children: [Btn('Më të reja', at > 0 ? () => setState(() => at--) : null), Btn('Më të vjetra', rows.length == 100 ? () => setState(() => at++) : null)]),
          ])),
    ]);
  }

  void open(J r) => modal<void>(context, 'Shitja #${r.i('number')}', wide: true, (_) => Fetch('/sales/${r.s('id')}', (context, d) => Load(d, () => _detail(context, d))));

  Widget _detail(BuildContext context, Q d) {
    final s = d.row!, items = s.l('items'), returns = s.l('returns'), done = s.s('status') == 'completed';
    void changed() {
      d.reload();
      q.reload();
    }

    return Gap([
      Muted('${fmtTime(s.sn('soldAt'))}, ${s.s('userName')}, ${s.s('store')}, ${s.s('register')}${s.sn('customer') == null ? '' : ', klienti ${s.s('customer')}'}${s.b('offline') ? ', kryer pa internet' : ''}', small: false),
      if (s.s('status') == 'voided') Note('Anuluar nga ${s.s('voidedByName')} më ${fmtTime(s.sn('voidedAt'))}: ${s.s('voidReason')}', bad: true),
      Tbl<J>(items, [
        Col('Produkti', (i) => i.n('returnedQty') > 0 ? two(i.s('name'), 'Kthyer ${qty(i.n('returnedQty'))}') : i.s('name')), Col('Sasia', (i) => '${qty(i.n('qty'))} ${i.s('unit')}', right: true), Col('Çmimi', (i) => money(i.n('unitPrice')), right: true, hide: true),
        Col('Zbritja', (i) => i.n('discount') > 0 ? money(i.n('discount')) : '—', right: true, hide: true), Col('Totali', (i) => money(i.n('total')), right: true),
      ]),
      PL([if (s.n('discount') > 0) ('Zbritje gjithsej', money(s.n('discount')), 0), for (final p in s.l('payments')) (kMethods[p.s('method')]!, money(p.n('amount')), 0), ('Totali', money(s.n('total')), 2)]),
      for (final r in returns)
        Row(children: [Expanded(child: two('Kthim: ${r.s('reason')}', '${fmtTime(r.sn('createdAt'))}, ${r.s('userName')}, ${kMethods[r.s('method')]}${r.b('restock') ? '' : ', malli nuk u fut në stok'}')), Amount('-${money(r.n('total'))}', color: context.p.bad)]),
      Wrap(alignment: WrapAlignment.end, spacing: 9, runSpacing: 9, children: [
        if (done && session.can('sales.void') && !s.has('shiftClosedAt') && returns.isEmpty)
          Btn('Anulo shitjen', () => ask(context, 'Anulo shitjen #${s.i('number')}', text: 'Malli kthehet në stok dhe paratë dalin nga arka.', label: 'Arsyeja', submit: 'Anulo shitjen', onOk: (reason) async {
                await api.call('/sales/${s.s('id')}/void', body: {'reason': reason});
                toast('Shitja u anulua.');
                changed();
              }), kind: K.danger),
        if (done && session.can('sales.refund') && items.any((i) => i.n('returnedQty') < i.n('qty'))) Btn('Kthim malli', () => _return(context, s, changed)),
        Btn('Printo', () => printer.receipt(s, session.business, session.stores.where((x) => x.s('id') == s.s('storeId')).firstOrNull).catchError(fail), icon: LucideIcons.printer),
      ]),
    ]);
  }

  void _return(BuildContext context, J s, void Function() changed) {
    final counts = <String, String>{}, reason = ctl(), reg = TillRef(), rid = newId();
    var method = s.l('payments').any((p) => p.s('method') == 'credit') ? 'credit' : 'cash', restock = true;
    double left(J i) => round3(i.n('qty') - i.n('returnedQty'));
    modal<void>(context, 'Kthim nga shitja #${s.i('number')}', (m) => Live(builder: (_, set) {
          final items = [for (final i in s.l('items')) (i, parseNum(counts[i.s('id')]) ?? 0)].where((x) => x.$2 > 0).toList();
          final total = items.fold(0, (a, x) => a + (x.$1.n('total') * x.$2 / x.$1.n('qty') * 100).round());
          return FormBox(submit: 'Kthe ${money(euro(total))}', onSave: () async {
            if (items.isEmpty) throw const Fail('Shkruani sasinë e kthyer.');
            final r = await api.call('/sales/${s.s('id')}/return', body: {'id': rid, 'registerId': method == 'cash' ? reg.id : null, 'reason': reason.text.trim(), 'method': method, 'restock': restock, 'items': [for (final (i, n) in items) {'saleItemId': i.s('id'), 'qty': n}]}) as Map;
            toast('Kthimi u regjistrua: ${money((r['total'] as num).toDouble())}');
            if (m.mounted) Navigator.pop(m);
            changed();
          }, children: [
            Tbl<J>([for (final i in s.l('items')) if (left(i) > 0) i], [
              Col('Produkti', (i) => two(i.s('name'), 'deri në ${qty(left(i))} ${i.s('unit')}')),
              Col('Kthehet', (i) => Row(mainAxisSize: MainAxisSize.min, children: [Btn('Krejt', () => set(() => counts[i.s('id')] = numText(left(i))), small: true), const SizedBox(width: 6), Cell('Sasia: ${i.s('name')}', counts[i.s('id')] ?? '', (v) => set(() => counts[i.s('id')] = v), placeholder: '0')]), right: true, w: 190),
            ]),
            Half(Sel('Paratë kthehen', method, [('cash', 'Cash nga arka'), ('card', 'Në kartelë'), if (s.has('customerId')) ('credit', 'Zbritet nga borxhi')], (v) => set(() => method = v))),
            if (method == 'cash') Half(TillField(s.s('storeId'), reg)),
            Txt('Arsyeja', reason, required: true),
            Check('Malli është i mirë dhe kthehet në stok', restock, (v) => set(() => restock = v)),
          ]);
        }));
  }
}

/// Arka e hapur nga e cila dalin (ose hyjnë) paratë.
class TillRef {
  String? id;
}

class TillField extends StatelessWidget {
  const TillField(this.storeId, this.ref, {super.key});
  final String storeId;
  final TillRef ref;
  @override
  Widget build(BuildContext context) => Fetch('/settings/open-registers', (_, q) => Load(q, () {
        final l = q.list.where((r) => r.s('storeId') == storeId).toList();
        if (l.isEmpty) return const Note('Asnjë arkë nuk është e hapur në këtë pikë.');
        if (!l.any((r) => r.s('id') == ref.id)) ref.id = l.first.s('id');
        return Sel('Nga cila arkë', ref.id!, [for (final r in l) (r.s('id'), '${r.s('name')} · ${r.s('store')}')], (v) => ref.id = v);
      }));
}

const kPay = [('cash', 'Cash (jashtë arkës)'), ('till', 'Cash nga arka'), ('bank', 'Bankë'), ('card', 'Kartelë')];

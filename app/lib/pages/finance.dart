import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/dates.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/print.dart';
import '../core/session.dart';
import '../theme.dart';
import '../ui.dart';
import 'pos.dart' show newId;
import 'recurring.dart';
import 'sales.dart';
import 'week.dart';

const _cats = ['Qiraja', 'Rryma', 'Uji', 'Internet/Telefon', 'Pagat', 'Transporti', 'Mirëmbajtja', 'Tatime', 'Tjetër'];

class FinancePage extends StatefulWidget {
  const FinancePage({super.key});
  @override
  State<FinancePage> createState() => _FinancePageState();
}

class _FinancePageState extends State<FinancePage> with Queries, Wishes {
  Period p = (from: '${today().substring(0, 8)}01', to: today());
  late final f = query(), e = query(), again = query(), week = query();
  void reload() {
    f.reload();
    e.reload();
    again.reload();
    week.reload();
  }

  @override
  Widget build(BuildContext context) {
    final see = session.can('reports.view') && session.can('products.cost'), spend = session.can('expenses.manage');
    final range = qs({'storeId': session.storeId, 'from': p.from, 'to': p.to});
    f.use(see ? '/reports/finance$range' : null);
    e.use(spend ? '/expenses$range' : null);
    again.use(spend ? '/expenses/recurring${qs({'storeId': session.storeId})}' : null);
    week.use(spend || session.can('supply.pay') ? '/reports/week${qs({'storeId': session.storeId})}' : null);
    return PageBody(title: 'Financat', onRefresh: reload, actions: [if (spend) Btn('Shpenzim i ri', add, icon: LucideIcons.plus, kind: K.primary)], children: [
      if (week.row case final w?) WeekPanel(w),
      if (spend) Recurring(again, _cats, reload),
      PeriodPicker(p, (v) => setState(() => p = v)),
      if (see) Load(f, () => _profit(f.row!)),
      if (spend)
        Load(e, () => Panel(flush: true, title: 'Shpenzimet', child: Tbl<J>(e.list, [
              Col('Data', (x) => fmtDate(x.sn('spentOn'))), Col('Lloji', (x) => two(x.s('category'), x.sn('note'))), Col('Pagesa', (x) => kMethods[x.s('method')], hide: true), Col('Kush', (x) => x.s('userName'), hide: true), Col('Shuma', (x) => money(x.n('amount')), right: true),
              Col('', (x) => x.b('queued') ? const Pill('Pret internetin', Tone.warn) : Btn('Fshi', () => ask(context, 'Fshi shpenzimin', submit: 'Fshi', text: '${x.s('category')}, ${money(x.n('amount'))}. Fshirja mbetet e shënuar në historinë e aktiviteteve.', onOk: (_) async {
                    await api.call('/expenses/${x.s('id')}', method: 'DELETE');
                    reload();
                  }), small: true, kind: K.danger), right: true),
            ], empty: 'Asnjë shpenzim në këtë periudhë.'))),
    ]);
  }

  Widget _profit(J d) {
    final net = d.n('netProfit'), loss = d.n('losses'), stock = d.j('stockValue'), buy = d.j('purchases');
    return Cols([
      Panel(title: 'Pasqyra e fitimit', child: PL([
        ('Shitjet (pa kthimet)', money(d.n('revenue')), 0), ('TVSH e përfshirë', money(-d.n('vat')), 0), ('Kosto e mallit të shitur (pa TVSH)', money(-d.n('cost')), 0), ('Fitimi bruto', money(d.n('profit')), 1),
        for (final x in d.l('expenses')) (x.s('category'), money(-x.n('amount')), 0), if (loss != 0) ('Humbje malli (dëmtime, inventar)', money(-loss), 0),
        ('Fitimi neto', Amount(money(net), color: net < 0 ? context.p.bad : context.p.good), 2),
      ])),
      Gap([
        Stats([Stat('Furnizime në periudhë', money(buy.n('total')), sub: '${buy.i('count')} pranime'), Stat('Vlera e stokut (blerje)', money(stock.n('cost')), sub: 'Me çmim shitjeje ${money(stock.n('retail'))}'), Stat('U detyrohemi distributorëve', money(d.n('supplierDebt'))), Stat('Na detyrohen klientët', money(d.n('customerDebt')))]),
        const Muted('Furnizimet nuk zbriten nga fitimi: malli bëhet kosto kur shitet. Pasqyra shërben për drejtimin e marketit dhe nuk zëvendëson deklarimin tatimor.'),
      ]),
    ]);
  }

  @override
  String get wishPage => 'finance';
  @override
  void take(String what, J of) => what == 'pay' ? payRecurring(context, of, reload) : add();

  void add() {
    final id = newId(), sum = ctl(), note = ctl(), other = ctl(), reg = TillRef(), store = session.store;
    var cat = '', method = 'cash', date = today();
    modal<void>(context, 'Shpenzim i ri, ${store.s('name')}', (m) => Live(builder: (_, set) => FormBox(onSave: () async {
          final kind = cat == '+' ? other.text.trim() : cat, n = parseNum(sum.text) ?? 0;
          if (n <= 0) throw const Fail('Shkruani shumën.');
          if (!await sure(m, [
            if (n >= 5000) 'Shpenzimi është ${money(n)}. A është shuma e saktë?',
            if (e.list.any((x) => x.s('category') == kind && x.n('amount') == n && x.s('spentOn') == date)) 'Një shpenzim i njëjtë ($kind, ${money(n)}) është regjistruar për këtë datë.',
          ])) {
            return;
          }
          final r = await session.act('Shpenzim: $kind', '/expenses', {'id': id, 'storeId': store.s('id'), 'category': kind, 'amount': n, 'method': method, 'registerId': method == 'till' ? reg.id : null, 'spentOn': date, 'note': orNull(note)}, key: id, total: n,
              queued: () => session.patchList('/expenses?', date, store.s('id'), (l) => [{'id': id, 'spentOn': date, 'category': kind, 'note': orNull(note), 'method': method, 'userName': session.me.s('name'), 'amount': n, 'queued': true}, ...l]));
          toast(said(r, 'Shpenzimi u regjistrua.'));
          if (m.mounted) Navigator.pop(m);
          reload();
        }, children: [
          Half(Sel('Lloji', cat, [for (final c in _cats) (c, c), ('+', 'Lloj i ri…')], (v) => set(() => cat = v), required: true)), Half(Txt('Shuma', sum, number: true, required: true, placeholder: '0,00')),
          if (cat == '+') Txt('Emri i llojit', other, required: true, auto: true),
          Half(Sel('Paguar me', method, kPay, (v) => set(() => method = v))),
          Half(method == 'till' ? TillField(store.s('id'), reg) : DateField('Data', date, (v) => set(() => date = v), last: today())), Txt('Shënim', note),
        ])));
  }
}

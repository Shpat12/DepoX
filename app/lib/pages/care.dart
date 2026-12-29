import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/session.dart';
import '../ui.dart';

/// Kujdesi i secilit punëtor: anulimet, kthimet, zbritjet dhe diferencat, krah njëri-tjetrit.
class CareTab extends StatefulWidget {
  const CareTab({super.key});
  @override
  State<CareTab> createState() => _CareTabState();
}

class _CareTabState extends State<CareTab> with Queries {
  Period p = (from: today(-29), to: today());
  late final q = query();
  String get range => qs({'storeId': session.storeId, 'from': p.from, 'to': p.to});
  static const _kinds = {'void': 'Anulim', 'return': 'Kthim', 'discount': 'Zbritje', 'till': 'Diferencë në arkë', 'waste': 'Mall i hequr'};

  @override
  Widget build(BuildContext context) {
    q.use('/reports/staff$range');
    Widget times(int n, double sum) => n == 0 ? const Text('—') : two('$n', money(sum));
    return Gap(by: 14, [
      PeriodPicker(p, (v) => setState(() => p = v)),
      Load(q, () => Panel(flush: true, child: Tbl<J>(q.list, [
            Col('Punëtori', (r) => two(r.s('name'), '${r.i('sales')} shitje, ${money(r.n('revenue'))}')), Col('Anulime', (r) => times(r.i('voids'), r.n('voided')), right: true), Col('Kthime', (r) => times(r.i('returns'), r.n('returned')), right: true, hide: true),
            Col('Zbritje', (r) => times(r.i('discounts'), r.n('discounted')), right: true, hide: true), Col('Mungoi në arkë', (r) => r.n('short') == 0 ? const Text('—') : Diff(r.n('short')), right: true), Col('Tepër në arkë', (r) => r.n('over') == 0 ? const Text('—') : Diff(r.n('over')), right: true, hide: true),
            if (session.can('products.cost')) Col('Mall i hequr', (r) => times(r.i('wastes'), r.n('wasted')), right: true, hide: true),
          ], onRow: one, empty: 'Asnjë punë në këtë periudhë.'))),
      const Muted('Shifrat tregojnë vetëm ku ia vlen të shikoni, jo fajin: kush punon më shumë, ka edhe më shumë anulime. Klikoni punëtorin për secilin veprim.'),
    ]);
  }

  void one(J r) => modal<void>(context, r.s('name'), wide: true, (m) => Fetch('/reports/staff/${r.s('id')}$range', (_, d) => Load(d, () => Tbl<J>(d.list, [
            Col('Koha', (x) => two(_kinds[x.s('kind')] ?? x.s('kind'), fmtTime(x.sn('at')))), Col('Çka', (x) => two(x.s('what'), x.sn('why'))), Col('Vlera', (x) => !x.has('amount') ? '—' : x.s('kind') == 'till' ? Diff(x.n('amount')) : Amount(money(x.n('amount'))), right: true),
          ], empty: 'Asnjë anulim, kthim, zbritje ose diferencë.'))));
}

/// Çka gjeti ose ktheu puna me programin: vetëm shuma të shënuara, asgjë e hamendësuar.
class SavedTab extends StatefulWidget {
  const SavedTab({super.key});
  @override
  State<SavedTab> createState() => _SavedTabState();
}

class _SavedTabState extends State<SavedTab> with Queries {
  Period p = (from: '${today().substring(0, 8)}01', to: today());
  late final q = query();
  @override
  Widget build(BuildContext context) {
    q.use('/reports/saved${qs({'storeId': session.storeId, 'from': p.from, 'to': p.to})}');
    return Gap(by: 14, [
      PeriodPicker(p, (v) => setState(() => p = v)),
      Load(q, () {
        final d = q.row!, debt = d.j('collected'), back = d.j('returned'), miss = d.j('missing');
        return Gap(by: 14, [
          Stats([
            Stat('Borxhe të arkëtuara', money(debt.n('total')), sub: '${debt.i('count')} pagesa${debt.n('reminded') > 0 ? ', ${money(debt.n('reminded'))} pas kujtesës' : ''}'),
            Stat('Mall i kthyer te distributorët', money(back.n('total')), sub: '${back.i('count')} kthime'),
            Stat('Mungesa të gjetura', money(miss.n('total')), sub: '${miss.i('count')} nga ${miss.i('counted')} produkte të numëruara'),
          ]),
          const Panel(child: Gap([
            Text('Borxhet e arkëtuara: paratë që klientët i sollën në këtë kohë.'),
            Text('Malli i kthyer: para që do të humbeshin nëse skadonte në raft.'),
            Text('Mungesat e gjetura: mall që programi e kishte, por në raft nuk ishte. Paratë kanë humbur, por tani e dini ku dhe mund ta ndaloni.'),
          ])),
        ]);
      }),
    ]);
  }
}

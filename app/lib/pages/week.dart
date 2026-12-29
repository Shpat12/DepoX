import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../shell.dart';
import '../theme.dart';
import '../ui.dart';

/// Paratë e javës: çka duhet paguar brenda 7 ditësh, dhe a mjaftojnë paratë në arka. Bosh kur nuk duhet paguar asgjë.
class WeekPanel extends StatelessWidget {
  const WeekPanel(this.w, {super.key});
  final J w;
  @override
  Widget build(BuildContext context) {
    final rows = w.l('rows'), total = w.n('total'), cash = w.nn('cash'), left = cash == null ? 0.0 : euro(cents(total) - cents(cash));
    if (rows.isEmpty) return const SizedBox.shrink();
    final p = context.p;
    return Panel(flush: true, title: 'Këtë javë duhen ${money(total)}', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Tbl<J>(rows, [
        Col('Kujt', (r) => two(r.sn('note') == null || r.s('kind') == 'supplier' ? r.s('name') : '${r.s('name')}, ${r.s('note')}', r.s('kind') == 'supplier' ? (r.i('bills') == 1 ? '1 faturë' : '${r.i('bills')} fatura') : 'përsëritet')),
        Col('Afati', (r) => r.b('late') ? Pill(fmtDate(r.sn('due')), Tone.bad) : Text(r.s('due') == today() ? 'Sot' : fmtDate(r.sn('due')))), Col('Shuma', (r) => Amount(money(r.n('amount')), bold: true), right: true),
        Col('', (r) => Btn('Paguaj', () => r.s('kind') == 'supplier' ? goTo('supply', 'one', r) : goTo('finance', 'pay', r), small: true), right: true, w: 100),
      ]),
      Padding(padding: const EdgeInsets.fromLTRB(14, 11, 14, 13), child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (cash != null) ...[
          Icon(left > 0 ? LucideIcons.triangleAlert : LucideIcons.circleCheck, size: 18, color: left > 0 ? p.warn : p.good),
          Text('Në arka tani: ${money(cash)}.'), Text(left > 0 ? 'Mungojnë ${money(left)}.' : 'Mjaftojnë.', style: TextStyle(fontWeight: FontWeight.w700, color: left > 0 ? p.warn : p.good)),
        ],
        if (w.n('undated') > 0) Muted('Pa afat të shënuar: ${money(w.n('undated'))} te distributorët.'),
      ])),
    ]));
  }
}

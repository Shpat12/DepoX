import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/session.dart';
import '../theme.dart';
import '../ui.dart';
import 'pos.dart' show newId;

/// Pesë produktet e ditës. Sasia e sistemit nuk tregohet para numërimit, që të numërohet vërtet.
class TodayCount extends StatefulWidget {
  const TodayCount(this.sid, this.done, {super.key});
  final String sid;
  final void Function() done;
  @override
  State<TodayCount> createState() => _TodayCountState();
}

class _TodayCountState extends State<TodayCount> with Queries, Busy {
  late final q = query();
  final n = <String, String>{};
  String key = newId();
  String get path => '/stock/today?storeId=${widget.sid}';

  Future<void> save(List<J> rows) => run(() async {
        final done = [for (final r in rows) if ((n[r.s('id')] ?? '').trim().isNotEmpty) r];
        checkNumbers([for (final r in done) n[r.s('id')]!]);
        if (done.isEmpty) throw const Fail('Shkruani sasinë për së paku një produkt.');
        final items = [for (final r in done) {'productId': r.s('id'), 'counted': parseNum(n[r.s('id')])}];
        if (items.any((i) => i['counted'] == null || (i['counted'] as double) < 0)) throw const Fail('Kontrolloni sasitë.');
        // Sistemi pyet vetëm kur dallimi është i madh, pa thënë sa pret.
        final have = {for (final p in J.list((await api.read('/products?storeId=${widget.sid}')).data)) p.s('id'): p.n('qty')};
        if (!mounted) return;
        if (!await sure(context, [for (final r in done) if (have[r.s('id')] case final h? when (parseNum(n[r.s('id')])! - h).abs() >= (h.abs() / 2 > 20 ? h.abs() / 2 : 20)) '«${r.s('name')}»: ${qty(parseNum(n[r.s('id')]))} ${r.s('unit')} është larg nga sistemi. Numërojeni edhe një herë, edhe në depo.'], title: 'Diferenca të mëdha')) return;
        final r = await session.act('Numërimi i ditës, ${items.length} produkte', '/stock/inventory', {'storeId': widget.sid, 'items': items, 'note': 'Numërimi i ditës'}, key: key, queued: () {
          session.patchStock(widget.sid, {for (final i in items) '${i['productId']}': i['counted'] as double}, set: true);
          final by = {for (final i in items) i['productId']: i['counted'] as double};
          local.patchCached(session.uid, (p) => p == path, (l) => [for (final x in l as List) by.containsKey((x as Map)['id']) ? {...x, 'counted': true, 'diff': round3(by[x['id']]! - (have[x['id']] ?? 0))} : x]);
        });
        key = newId();
        n.clear();
        toast(r == null ? said(r, 'Numërimi u ruajt.') : r['changed'] == 0 ? 'U ruajt. Të gjitha janë në rregull.' : 'U ruajt, ${r['changed']} me diferencë.');
        q.reload();
        widget.done();
      });

  @override
  Widget build(BuildContext context) {
    q.use(path);
    return Load(q, () {
      final rows = q.list, left = [for (final r in rows) if (!r.b('counted')) r];
      if (rows.isEmpty) return const SizedBox.shrink();
      return Panel(flush: true, title: left.isEmpty ? 'Numërimi i ditës u krye' : 'Numëro ${left.length} produkte sot', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Tbl<J>(rows, [
          Col('Produkti', (r) => r.s('name')),
          Col('Numëruar', (r) => r.b('counted') ? Icon(LucideIcons.circleCheck, size: 20, color: context.p.good, semanticLabel: 'U numërua') : Cell('Sot: ${r.s('name')}', n[r.s('id')] ?? '', (v) => n[r.s('id')] = v), right: true, w: 120),
          Col('Diferenca', (r) => !r.b('counted') ? '—' : r.n('diff') == 0 ? const Pill('Në rregull', Tone.good) : Pill('${r.n('diff') > 0 ? '+' : ''}${qty(r.n('diff'))} ${r.s('unit')}', r.n('diff') < 0 ? Tone.bad : Tone.warn), right: true),
        ]),
        if (left.isNotEmpty) Padding(padding: const EdgeInsets.all(12), child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, runSpacing: 10, children: [
          const Muted('Zgjidhen ato që shiten ose kushtojnë më shumë. Nesër janë të tjera.'), Btn('Ruaj numërimin', () => save(rows), kind: K.primary, busy: busy),
        ])),
      ]));
    });
  }
}

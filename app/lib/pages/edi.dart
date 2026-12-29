import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/json.dart';
import '../core/session.dart';
import '../files.dart';
import '../shell.dart';
import '../ui.dart';
import 'hours.dart' show lastMonths;

/// Libri i Shitjes dhe Libri i Blerjes, në mostrën e ATK-së.
Future<void> ediBooks(BuildContext context) => modal<void>(context, 'Librat për EDI', (m) => const _Edi());

class _Edi extends StatefulWidget {
  const _Edi();
  @override
  State<_Edi> createState() => _EdiState();
}

class _EdiState extends State<_Edi> with Queries, Busy {
  late final q = query();
  String month = lastMonths(2).last.$1;
  Future<void> save(String book) => run(() async => saveDoc('${book == 'sales' ? 'Libri-i-Shitjes' : 'Libri-i-Blerjes'}-${month.substring(0, 7)}.xlsx', await api.download('/reports/edi?month=$month&book=$book')));

  @override
  Widget build(BuildContext context) {
    q.use('/reports/edi/check?month=$month');
    return Gap([
      Align(alignment: Alignment.centerLeft, child: SizedBox(width: 210, child: Sel('Muaji', month, lastMonths(13), (v) => setState(() => month = v)))),
      Load(q, () {
        final d = q.row!, l = d.l('problems');
        return Gap([
          Text('${d.i('sales')} rreshta te shitjet, ${d.i('purchases')} te blerjet.'),
          if (l.isNotEmpty) Panel(flush: true, title: 'Rregulloni para dërgimit', child: Tbl<J>(l, [
            Col('Çka mungon', (p) => Text(p.s('text'), style: TextStyle(fontWeight: p.b('bad') ? FontWeight.w600 : null))),
            Col('', (p) => p.has('supplierId') && session.can('supply.manage') ? Btn('Hape', () {
                  Navigator.pop(context);
                  goTo('supply', 'one', J({'id': p.s('supplierId')}));
                }, small: true) : const SizedBox(), right: true, w: 90),
          ])) else const Note('Çdo distributor i ka numrat. Librat janë gati.'),
          Wrap(spacing: 9, runSpacing: 9, children: [
            Btn('Libri i Shitjes', () => save('sales'), icon: LucideIcons.fileSpreadsheet, kind: K.primary, busy: busy), Btn('Libri i Blerjes', () => save('purchases'), icon: LucideIcons.fileSpreadsheet, kind: K.primary, busy: busy),
          ]),
          const Muted('Ngarkohen te EDI nga data 1 deri 20 e muajit tjetër. Shitjet e arkës dalin si qarkullim ditor (kodi 1). Faturat e qirasë, rrymës dhe importet nuk janë këtu: shtojini vetë ose jepjani kontabilistit.'),
        ]);
      }),
    ]);
  }
}

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/json.dart';
import '../core/session.dart';
import '../files.dart';
import '../shell.dart';
import '../ui.dart';
import 'hours.dart' show lastMonths;

/// Libri i Shitjes dhe Libri i Blerjes, në mostrën e ATK-së.
Future<void> ediBooks(BuildContext context) => modal<void>(context, 'Librat për EDI', (m) => const _Edi());

/// Ora për këtë kujtesë; provat e zëvendësojnë.
DateTime Function() stockClock = DateTime.now;

/// Nga 31 dhjetori deri më 10 janar: dita e listës, kur nuk është nxjerrë ende në këtë pajisje.
String? stockListDue() {
  final n = stockClock(), y = n.month == 12 && n.day == 31 ? n.year : n.month == 1 && n.day <= 10 ? n.year - 1 : null;
  return y == null || !session.can('reports.view') || !session.can('products.cost') || local.flag('stockList:${session.businessId}:$y') ? null : '$y-12-31';
}

/// Malli në stok në fund të një dite (ligji 08/L-257, neni 6.5).
Future<void> stockList(BuildContext context, [String? day]) {
  final now = DateTime.now();
  var d = day ?? (now.month == 1 ? '${now.year - 1}-12-31' : today());
  return modal<void>(context, 'Lista e stokut', (m) => Live(builder: (_, set) => FormBox(submit: 'Ruaj Excel', onSave: () async {
        await saveDoc('Stoku-$d.xlsx', await api.download('/reports/stock-list${qs({'storeId': session.storeId, 'date': d})}'));
        if (d.endsWith('-12-31')) local.setFlag('stockList:${session.businessId}:${d.substring(0, 4)}', true);
        if (m.mounted) Navigator.pop(m);
      }, children: [
        const Text('Çdo biznes duhet ta ketë gati deri më 10 janar listën e mallit që kishte më 31 dhjetor. Kontabilistit i duhet për bilancin.'),
        DateField('Malli në fund të ditës', d, (v) => set(() => d = v), last: today()),
        if (d == today()) const Muted('Dita nuk ka mbaruar: lista tregon stokun e tanishëm.'),
        const Muted('Llogaritet nga lëvizjet, prandaj del e njëjtë edhe pas disa ditësh. Numërojeni mallin para se ta nxirrni, që të përputhet me raftin.'),
      ])));
}

/// Distributorët mbi 500 € në vit (ligji 08/L-257, neni 1.26.2).
Future<void> bigPurchases(BuildContext context) {
  var y = '${DateTime.now().month < 4 ? DateTime.now().year - 1 : DateTime.now().year}';
  return modal<void>(context, 'Blerjet mbi 500 €', (m) => Live(builder: (_, set) => FormBox(submit: 'Ruaj Excel', onSave: () async {
        await saveDoc('Blerjet-mbi-500-$y.xlsx', await api.download('/reports/big-purchases?year=$y'));
        if (m.mounted) Navigator.pop(m);
      }, children: [
        const Text('Distributorët nga të cilët keni blerë mbi 500 € në vit, me NUI dhe shumat. A duhet dorëzuar kjo pasqyrë kur dorëzoni Librin e Blerjes, e thotë kontabilisti.'),
        Sel('Viti', y, [for (var x = DateTime.now().year; x >= DateTime.now().year - 5; x--) ('$x', '$x')], (v) => set(() => y = v)),
      ])));
}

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
            Col('', (p) => p.b('invoice') ? Btn('Lësho', () {
                  Navigator.pop(context);
                  goTo('customers', 'waiting');
                }, small: true) : p.has('supplierId') && session.can('supply.manage') ? Btn('Hape', () {
                  Navigator.pop(context);
                  goTo('supply', 'one', J({'id': p.s('supplierId')}));
                }, small: true) : const SizedBox(), right: true, w: 90),
          ])) else const Note('Çdo distributor i ka numrat. Librat janë gati.'),
          Wrap(spacing: 9, runSpacing: 9, children: [
            Btn('Libri i Shitjes', () => save('sales'), icon: LucideIcons.fileSpreadsheet, kind: K.primary, busy: busy), Btn('Libri i Blerjes', () => save('purchases'), icon: LucideIcons.fileSpreadsheet, kind: K.primary, busy: busy),
          ]),
          const Muted('Ngarkohen te EDI nga data 1 deri 20 e muajit tjetër. Shitjet e arkës dalin si qarkullim ditor (kodi 1), dhe secila faturë tatimore në rreshtin e vet. Faturat e qirasë, rrymës dhe importet nuk janë këtu: shtojini vetë ose jepjani kontabilistit.'),
        ]);
      }),
    ]);
  }
}

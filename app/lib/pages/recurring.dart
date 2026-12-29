import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/dates.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/session.dart';
import '../ui.dart';
import 'hours.dart' show monthName;
import 'pos.dart' show newId;
import 'sales.dart';

const _every = [('1', 'Çdo muaj'), ('2', 'Çdo 2 muaj'), ('3', 'Çdo 3 muaj'), ('6', 'Çdo 6 muaj'), ('12', 'Çdo vit')];

/// Shpenzimet që përsëriten: shkruhen një herë, pastaj çdo muaj pyetet «A u pagua?».
class Recurring extends StatelessWidget {
  const Recurring(this.q, this.cats, this.done, {super.key});
  final Q q;
  final List<String> cats;
  final void Function() done;

  @override
  Widget build(BuildContext context) => Load(q, () => Panel(flush: true, title: 'Shpenzimet që përsëriten', actions: [Btn('Shto', () => edit(context, null), icon: LucideIcons.plus, small: true)], child: Tbl<J>(q.list, [
        Col('Lloji', (r) => two('${r.s('category')}${r.sn('note') == null ? '' : ', ${r.s('note')}'}', '${_every.firstWhere((e) => e.$1 == '${r.i('every')}', orElse: () => _every.first).$2}, data ${r.i('day')}')),
        Col('Afati', (r) => !r.has('due') ? const Text('—') : r.i('late') > 1 ? Pill('${r.i('late')} pa paguar', Tone.bad) : r.s('due').compareTo(today()) < 0 ? Pill(fmtDate(r.sn('due')), Tone.bad) : Text(fmtDate(r.sn('due')))), Col('Shuma', (r) => money(r.n('amount')), right: true),
        Col('', (r) => r.has('due') ? Btn('U pagua', () => payRecurring(context, r, done), small: true, kind: r.s('due').compareTo(today(7)) <= 0 ? K.primary : K.plain) : const SizedBox(), right: true, w: 108),
      ], onRow: (r) => edit(context, r), empty: 'Shtoni qiranë, rrymën ose internetin një herë. Çdo muaj programi ju pyet a u pagua.')));

  void edit(BuildContext context, J? r) {
    final id = r?.s('id') ?? newId(), sum = ctl(numText(r?.nn('amount'))), note = ctl(r?.s('note')), day = ctl('${r?.i('day') ?? DateTime.now().day}'), other = ctl();
    var cat = r?.s('category') ?? '', every = '${r?.i('every') ?? 1}';
    final store = session.store;
    modal<void>(context, r == null ? 'Shpenzim që përsëritet' : '${r.s('category')}, përsëritet', (m) => Live(builder: (_, set) => FormBox(extra: r == null ? null : Btn('Ndale', () async {
          if (await ask(m, 'Ndal «${r.s('category')}»', text: 'Programi nuk pyet më për të. Pagesat e bëra mbeten.', submit: 'Ndale', onOk: (_) => api.call('/expenses/recurring/$id', method: 'DELETE')) && m.mounted) {
            Navigator.pop(m);
            done();
          }
        }, kind: K.danger), onSave: () async {
          final n = parseNum(sum.text) ?? 0, d = int.tryParse(day.text.trim()) ?? 0, kind = cat == '+' ? other.text.trim() : cat;
          if (n <= 0) throw const Fail('Shkruani shumën.');
          if (d < 1 || d > 31) throw const Fail('Data është nga 1 deri 31.');
          if (!await sure(m, [if (r == null && q.list.any((x) => x.s('category') == kind && x.s('note') == note.text.trim())) '«$kind» përsëritet tashmë. Nëse janë dy të ndryshme, dalloni me shënim.'])) return;
          await api.call('/expenses/recurring${r == null ? '' : '/$id'}', method: r == null ? 'POST' : 'PUT', body: {'id': id, 'storeId': r?.s('storeId') ?? store.s('id'), 'category': kind, 'amount': n, 'day': d, 'every': int.parse(every), 'note': orNull(note), 'startsOn': today()});
          toast('U ruajt.');
          if (m.mounted) Navigator.pop(m);
          done();
        }, children: [
          Half(Sel('Lloji', cat, [for (final c in {...cats, if (cat.isNotEmpty && cat != '+') cat}) (c, c), ('+', 'Lloj i ri…')], (v) => set(() => cat = v), required: true)), Half(Txt('Shuma', sum, number: true, required: true, placeholder: '0,00', hint: 'Ndryshohet kur paguhet')),
          if (cat == '+') Txt('Emri i llojit', other, required: true, auto: true),
          Half(Sel('Sa shpesh', every, _every, (v) => set(() => every = v))), Half(Txt('Data në muaj', day, required: true, plain: true, keyboard: TextInputType.number, max: 2, hint: '31 = dita e fundit')), Txt('Shënim', note, placeholder: 'P.sh. depoja, numri i kontratës'),
        ])));
  }
}

/// «A u pagua?»: shuma del gati dhe ndryshohet, sepse rryma nuk është çdo muaj e njëjtë.
void payRecurring(BuildContext context, J r, void Function() done) {
  final id = newId(), sum = ctl(numText(r.n('amount'))), reg = TillRef(), store = r.sn('storeId') ?? session.store.s('id'), month = r.s('month'), name = r.sn('category') ?? r.s('name');
  var method = 'cash';
  modal<void>(context, '$name, ${monthName(month)}', (m) => Live(builder: (_, set) => FormBox(submit: 'Po, u pagua', extra: Btn('Kaloje këtë herë', () async {
        try {
          await api.call('/expenses/recurring/${r.s('id')}/skip', body: {'month': month});
          toast('$name për ${monthName(month)} u kalua pa pagesë.');
          if (m.mounted) Navigator.pop(m);
          done();
        } catch (e) {
          fail(e);
        }
      }), onSave: () async {
        final n = parseNum(sum.text) ?? 0;
        if (n <= 0) throw const Fail('Shkruani shumën.');
        if (!await sure(m, [if (n >= r.n('amount') * 3 || n <= r.n('amount') / 3) 'Zakonisht janë ${money(r.n('amount'))}, tani ${money(n)}. A është shuma e saktë?'])) return;
        final x = await session.act('$name, ${monthName(month)}', '/expenses', {'id': id, 'storeId': store, 'category': name, 'amount': n, 'method': method, 'registerId': method == 'till' ? reg.id : null, 'spentOn': today(), 'note': r.sn('note'), 'recurringId': r.s('id'), 'forMonth': month}, key: id, total: n, queued: () {
          session.patchList('/expenses?', today(), store, (l) => [{'id': id, 'spentOn': today(), 'category': name, 'note': r.sn('note'), 'method': method, 'userName': session.me.s('name'), 'amount': n, 'queued': true}, ...l]);
          local.patchCached(session.uid, (p) => p.startsWith('/expenses/recurring'), (l) => [for (final e in l as List) (e as Map)['id'] == r.s('id') ? ({...e, 'due': null, 'late': 0}) : e]);
        });
        toast(said(x, 'Pagesa u regjistrua.'));
        if (m.mounted) Navigator.pop(m);
        done();
      }, children: [
        Half(Txt('Shuma', sum, number: true, required: true, auto: true)), Half(Sel('Paguar me', method, kPay, (v) => set(() => method = v))), if (method == 'till') TillField(store, reg),
        Muted('Afati: ${fmtDate(r.sn('due'))}. Data e pagesës: sot.'),
      ])));
}

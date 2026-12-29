import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/dates.dart';
import '../core/json.dart';
import '../core/message.dart';
import '../core/money.dart';
import '../core/session.dart';
import '../ui.dart';
import 'people.dart';
import 'pos.dart' show newId;
import 'sales.dart';

const _types = {'sale': 'Shitje me borxh', 'void': 'Anulim', 'return': 'Kthim malli', 'payment': 'Pagesë', 'opening': 'Borxh i mëparshëm'};

class CustomersPage extends StatefulWidget {
  const CustomersPage({super.key});
  @override
  State<CustomersPage> createState() => _CustomersPageState();
}

class _CustomersPageState extends State<CustomersPage> with Queries, Wishes {
  @override
  String get wishPage => 'customers';
  @override
  void take(String what, J of) => what == 'new' ? edit(null) : detail(of);

  late final q = query();
  String text = '';
  @override
  Widget build(BuildContext context) {
    q.use('/customers');
    final s = text.trim().toLowerCase(), all = q.list;
    return PageBody(title: 'Klientët dhe borxhet', onRefresh: q.reload, actions: [Btn('Importo', () => importPeople(context, 'customers', q.reload), icon: LucideIcons.upload), Btn('Klient i ri', () => edit(null), icon: LucideIcons.plus, kind: K.primary)], children: [
      Stats([Stat('Na kanë borxh', money(all.fold(0.0, (a, c) => a! + c.n('balance')))), Stat('Klientë me borxh', all.where((c) => c.n('balance') > 0).length)]),
      SearchBox('Emri ose telefoni', (v) => setState(() => text = v)),
      Load(q, () => Panel(flush: true, child: Tbl<J>([for (final c in all) if (s.isEmpty || c.s('name').toLowerCase().contains(s) || c.s('phone').contains(s)) c], [
            Col('Klienti', (c) => two(c.s('name'), c.sn('phone'))), Col('Pagesa e fundit', (c) => fmtDate(c.sn('lastPayment')), hide: true), Col('Limiti', (c) => c.has('creditLimit') ? money(c.n('creditLimit')) : 'Pa limit', right: true, hide: true),
            Col('Borxhi', (c) => c.has('creditLimit') && c.n('balance') > c.n('creditLimit') ? Pill(money(c.n('balance')), Tone.bad) : Amount(money(c.n('balance')), bold: true), right: true),
          ], onRow: detail, empty: 'Asnjë klient. Shtoni klientët që blejnë me borxh.'))),
    ]);
  }

  void edit(J? c) {
    final name = ctl(c?.s('name')), phone = ctl(c?.s('phone')), note = ctl(c?.s('note')), limit = ctl(numText(c?.nn('creditLimit'))), debt = ctl(), key = newId();
    modal<void>(context, c?.s('name') ?? 'Klient i ri', (m) => FormBox(onSave: () async {
          final n = name.text.trim().toLowerCase(), owed = parseNum(debt.text) ?? 0;
          if (!await sure(m, [
            if (q.list.any((x) => x.s('id') != c?.s('id') && x.s('name').toLowerCase() == n)) 'Ekziston tashmë një klient me emrin «${name.text.trim()}».',
            if (owed >= 2000) 'Borxhi i vjetër është ${money(owed)}. A është shuma e saktë?',
          ])) {
            return;
          }
          final body = {'name': name.text.trim(), 'phone': orNull(phone), 'note': orNull(note), 'creditLimit': parseNum(limit.text), 'openingDebt': c == null ? parseNum(debt.text) : null, 'id': c == null ? key : null};
          if (c == null) {
            toast(said(await session.act('Klient i ri: ${name.text.trim()}', '/customers', body, kind: 'new', key: key, queued: () => lan.own({'k': {'id': key, 'name': name.text.trim(), 'phone': orNull(phone), 'creditLimit': parseNum(limit.text), 'balance': owed}})), 'U ruajt.'));
          } else {
            await api.call('/customers/${c.s('id')}', method: 'PUT', body: body);
            toast('U ruajt.');
          }
          if (m.mounted) Navigator.pop(m);
          q.reload();
        }, extra: c == null ? null : Btn('Fshi', () async {
          if (await ask(m, 'Fshi «${c.s('name')}»', text: 'Klienti hiqet nga lista, historia ruhet.', submit: 'Fshi', onOk: (_) => api.call('/customers/${c.s('id')}', method: 'DELETE')) && m.mounted) {
            Navigator.pop(m);
            q.reload();
          }
        }, kind: K.danger), children: [
          Txt('Emri', name, required: true, auto: true), Half(Txt('Telefoni', phone, keyboard: TextInputType.phone)), Half(Txt('Limiti i borxhit', limit, number: true, hint: 'Bosh = pa limit')),
          if (c == null) Txt('Borxhi nga fletorja e vjetër', debt, number: true, hint: 'Nëse ka', placeholder: '0,00'), Txt('Shënim', note),
        ]));
  }

  void detail(J row) => modal<void>(context, row.s('name'), wide: true, (m) => Fetch('/customers/${row.s('id')}', (context, d) => Load(d, () {
            final c = d.row!;
            return Gap([
              Wrap(spacing: 9, runSpacing: 9, crossAxisAlignment: WrapCrossAlignment.center, children: [
                const Text('Borxhi'), Amount(money(c.n('balance')), bold: true, size: 22), const SizedBox(width: 20),
                Btn('Ndrysho', () {
                  Navigator.pop(m);
                  edit(row);
                }),
                if (c.n('balance') > 0) Btn('Dërgo kujtesën', () => writeMessage(context, 'Kujtesë për ${c.s('name')}', phone: c.sn('phone'), text: 'Përshëndetje ${c.s('name')}, nga ${session.business.s('name')}: borxhi juaj është ${money(c.n('balance'))}. Faleminderit.', opened: () async {
                      try {
                        await session.act('Kujtesë për ${c.s('name')}', '/customers/${c.s('id')}/reminded', {});
                        d.reload();
                      } catch (e) {
                        fail(e);
                      }
                    }), icon: LucideIcons.send),
                if (c.n('balance') > 0) Btn('Prano pagesë', () => pay(context, c, () {
                      d.reload();
                      q.reload();
                    }), kind: K.primary),
              ]),
              if (c.sn('remindedAt') case final t?) Muted('Kujtesa e fundit: ${fmtTime(t)}'),
              Tbl<J>(c.l('ledger'), [Col('Koha', (l) => fmtTime(l.sn('createdAt'))), Col('Veprimi', (l) => two(_types[l.s('type')] ?? l.s('type'), l.sn('note'))), Col('Kush', (l) => l.s('userName'), hide: true), Col('Shuma', (l) => Diff(l.n('amount')), right: true)], empty: 'Asnjë veprim.'),
            ]);
          })));

  void pay(BuildContext context, J c, void Function() done) {
    final id = newId(), sum = ctl(numText(c.n('balance'))), reg = TillRef(), store = session.store.s('id');
    var method = 'till';
    modal<void>(context, 'Pagesë nga ${c.s('name')}', (m) => Live(builder: (_, set) => FormBox(submit: 'Regjistro pagesën', onSave: () async {
          final n = parseNum(sum.text) ?? 0;
          if (n <= 0 || cents(n) > cents(c.n('balance'))) throw Fail('Shuma duhet të jetë deri në ${money(c.n('balance'))}.');
          final r = await session.act('Pagesë borxhi nga ${c.s('name')}', '/customers/${c.s('id')}/payments', {'id': id, 'amount': n, 'method': method, 'registerId': method == 'till' ? reg.id : null}, key: id, total: n, queued: () {
            session.patchDebt(c.s('id'), -n);
            local.patchCached(session.uid, (p) => p == '/customers/${c.s('id')}', (d) => {
                  ...d as Map, 'balance': euro(cents(c.n('balance')) - cents(n)),
                  'ledger': [{'createdAt': DateTime.now().toUtc().toIso8601String(), 'type': 'payment', 'note': 'Pret internetin', 'userName': session.me.s('name'), 'amount': -n}, ...d['ledger'] as List],
                });
          });
          toast(said(r, 'Pagesa u regjistrua.'));
          if (m.mounted) Navigator.pop(m);
          done();
        }, children: [
          Half(Txt('Shuma', sum, number: true, required: true, auto: true)), Half(Sel('Mënyra', method, const [('till', 'Cash në arkë'), ('card', 'Kartelë'), ('bank', 'Bankë')], (v) => set(() => method = v))),
          if (method == 'till') TillField(store, reg),
        ])));
  }
}

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/barcode.dart';
import '../core/json.dart';
import '../core/money.dart';
import '../core/session.dart';
import '../main.dart';
import '../scanner.dart';
import '../theme.dart';
import '../ui.dart';
import 'import.dart';
import 'pos.dart' show newId;

/// Çmimet që duken gabim shkrimi: nën blerjen, zero, ose shumë larg çmimit të mëparshëm.
List<String> priceWarnings(double sale, double? cost, double? before) => [
      if (sale == 0) 'Çmimi i shitjes është 0,00 €.' else if (cost != null && cost > 0 && sale < cost) 'Çmimi i shitjes ${money(sale)} është më i ulët se blerja ${money(cost)}: shitet me humbje.',
      if (before != null && before > 0 && sale > 0 && (sale >= before * 2 || sale <= before / 2)) 'Çmimi ndryshon shumë: nga ${money(before)} në ${money(sale)}.',
      if (cost != null && cost > 0 && sale >= cost * 10) 'Çmimi i shitjes ${money(sale)} është dhjetë herë më i lartë se blerja.',
    ];

const _units = ['copë', 'kg', 'l', 'pako', 'm', 'arkë'];

class ProductsPage extends StatefulWidget {
  const ProductsPage({super.key});
  @override
  State<ProductsPage> createState() => _ProductsPageState();
}

class _ProductsPageState extends State<ProductsPage> with Queries {
  late final q = query(), cats = query();
  String text = '', cat = '';
  final costs = session.can('products.cost'), manage = session.can('products.manage'), price = session.can('products.price');
  void reload() {
    q.reload();
    cats.reload();
  }

  @override
  Widget build(BuildContext context) {
    q.use('/products${qs({'storeId': session.storeId})}');
    cats.use('/categories');
    final s = text.trim().toLowerCase();
    final rows = [for (final p in q.list) if ((cat.isEmpty || p.s('categoryId') == cat) && (s.isEmpty || p.s('name').toLowerCase().contains(s) || p.ss('barcodes').any((b) => b.contains(s)))) p];
    return PageBody(title: 'Produktet', onRefresh: reload, actions: [
      Btn('Etiketa (${rows.length})', rows.isEmpty ? null : () => rows.length > 60
          ? ask(context, 'Printo etiketat', text: 'Do të printohen ${rows.length} etiketa. Filtroni listën nëse ju duhen më pak.', submit: 'Printo', onOk: (_) => printer.labels(rows))
          : printer.labels(rows).catchError(fail), icon: LucideIcons.tag),
      if (manage) Btn('Kategoritë', () => categories(context)),
      if (manage && price) Btn('Importo', () => importProducts(context, reload), icon: LucideIcons.upload),
      if (manage) Btn('Produkt i ri', () => productForm(context, null, cats.list, reload), icon: LucideIcons.plus, kind: K.primary),
    ], children: [
      Filters([SearchBox('Emri ose barkodi', (v) => setState(() => text = v)), Sel('Kategoria', cat, [('', 'Çdo kategori'), for (final c in cats.list) (c.s('id'), c.s('name'))], (v) => setState(() => cat = v), bare: true)]),
      Load(q, () => Panel(flush: true, child: Tbl<J>(rows, [
            Col('Produkti', (p) => two(p.s('name'), p.ss('barcodes').firstOrNull ?? (p.sn('scaleCode') == null ? 'Pa barkod' : 'Peshore ${p.s('scaleCode')}'))), Col('Kategoria', (p) => p.sn('category') ?? '—', hide: true),
            if (costs) Col('Blerja', (p) => money(p.n('costPrice')), right: true, hide: true), Col('Shitja', (p) => Amount(money(p.n('salePrice')), bold: true), right: true),
            if (costs) Col('Marzha', (p) => p.n('salePrice') == 0 ? '—' : Amount('${((1 - p.n('costPrice') / p.n('salePrice')) * 100).round()}%', color: p.n('costPrice') >= p.n('salePrice') ? context.p.bad : null), right: true, hide: true),
            Col('Stoku', (p) => Amount('${qty(p.n('qty'))} ${p.s('unit')}', color: stockColor(context, p.n('qty'))), right: true),
          ], onRow: manage ? (p) => productForm(context, p, cats.list, reload) : price ? priceForm : null, empty: q.list.isEmpty ? 'Nuk keni ende produkte. Shtoni të parin ose importoni listën nga Excel ose nga programi i vjetër.' : 'Asnjë produkt për këtë kërkim.'))),
    ]);
  }

  void priceForm(J p) {
    final c = ctl(numText(p.n('salePrice')));
    modal<void>(context, p.s('name'), (m) => FormBox(onSave: () async {
          if (!await sure(m, priceWarnings(parseNum(c.text) ?? 0, p.nn('costPrice'), p.n('salePrice')))) return;
          final now = parseNum(c.text)!;
          toast(said(await session.act('Çmimi i «${p.s('name')}»: ${money(now)}', '/products/${p.s('id')}/price', {'salePrice': now}, queued: () => lan.own({'p': {p.s('id'): now}})), 'Çmimi u ndryshua.'));
          if (m.mounted) Navigator.pop(m);
          reload();
        }, children: [Txt('Çmimi i shitjes', c, number: true, big: true, auto: true, required: true)]));
  }

  void categories(BuildContext context) {
    final name = ctl();
    J? edit;
    modal<void>(context, 'Kategoritë', (m) => Live(builder: (_, set) => Fetch('/categories', (_, l) => Gap([
              FormBox(cancel: false, submit: edit == null ? 'Shto' : 'Riemërto', extra: edit == null ? null : Btn('Anulo', () => set(() {
                    edit = null;
                    name.clear();
                  })), onSave: () async {
                await api.call('/categories${edit == null ? '' : '/${edit!.s('id')}'}', method: edit == null ? 'POST' : 'PUT', body: {'name': name.text.trim()});
                name.clear();
                set(() => edit = null);
                l.reload();
              }, children: [Txt(edit == null ? 'Kategori e re' : 'Emri i ri për «${edit!.s('name')}»', name, required: true)]),
              Load(l, () => Gap(by: 6, [
                    for (final c in l.list)
                      Row(children: [
                        Expanded(child: Text(c.s('name'))),
                        Btn('Riemërto', () => set(() {
                              edit = c;
                              name.text = c.s('name');
                            }), small: true),
                        const SizedBox(width: 6),
                        Btn('Fshi', () => ask(m, 'Fshi «${c.s('name')}»', text: 'Produktet e saj mbeten pa kategori.', submit: 'Fshi', onOk: (_) async {
                              await api.call('/categories/${c.s('id')}', method: 'DELETE');
                              l.reload();
                            }), small: true, kind: K.danger),
                      ]),
                  ])),
            ])))).then((_) => reload());
  }
}

/// [code] është barkodi i skanuar që nuk u gjet. [created] merr id-në e produktit të ri kur ai krijohet gjatë pranimit:
/// atje stoku hyn me pranimin, prandaj stoku fillestar nuk pyetet.
Future<void> productForm(BuildContext context, J? p, List<J> cats, void Function() done, {String? code, String? title, void Function(String id)? created}) {
  final store = session.store, priced = session.can('products.price');
  final name = ctl(p?.s('name') ?? title), codes = ctl(p?.ss('barcodes').join(', ') ?? code), newCat = ctl(), sale = ctl(numText(p?.nn('salePrice'))), cost = ctl(numText(p?.nn('costPrice')));
  final vat = ctl(numText(p?.nn('vatRate') ?? session.business.n('defaultVat'))), min = ctl(numText(p?.nn('minStock') ?? 0)), scale = ctl(p?.s('scaleCode')), stock = ctl();
  final key = newId();
  var cat = p?.s('categoryId') ?? '', unit = p?.s('unit') ?? 'copë', quick = p?.b('quick') ?? false;
  return modal<void>(context, p?.s('name') ?? 'Produkt i ri', (m) => Live(builder: (_, set) {
        final s = parseNum(sale.text), c = parseNum(cost.text);
        return FormBox(onSave: () async {
          final s = parseNum(sale.text);
          if (s == null || s < 0) throw const Fail('Çmimi i shitjes nuk është i vlefshëm.');
          final list = codes.text.split(RegExp(r'[\s,;]+')).where((x) => x.isNotEmpty).toList(), rate = parseNum(vat.text) ?? 0, title = name.text.trim().toLowerCase();
          if (list.any((x) => x.length > 40)) throw const Fail('Barkodi është shumë i gjatë. Disa barkode ndahen me presje.');
          final all = await api.read('/products${qs({'storeId': session.storeId})}').then((r) => J.list(r.data)).catchError((_) => <J>[]);
          if (!m.mounted || !await sure(m, [
            if (all.any((x) => x.s('id') != p?.s('id') && x.s('name').toLowerCase() == title)) 'Ekziston tashmë një produkt me emrin «${name.text.trim()}».',
            if (s != p?.nn('salePrice') || p == null || parseNum(cost.text) != p.nn('costPrice')) ...priceWarnings(s, parseNum(cost.text), p?.n('salePrice')),
            if (![0, 8, 18].contains(rate)) 'TVSH-ja ${qty(rate)}% nuk është normë e Kosovës (0, 8 ose 18): kuponi fiskal nuk do të lëshohet.',
            for (final x in list) if (RegExp(r'^\d{13}$').hasMatch(x) && !validEan13(x) && !(p?.ss('barcodes').contains(x) ?? false)) 'Barkodi $x duket i shkruar gabim: shifra e fundit nuk përputhet.',
          ])) {
            return;
          }
          if (cat == '+' && !api.online.value) throw const Fail('Kategoria e re krijohet vetëm me lidhje me serverin. Zgjidhni një që ekziston.');
          final cid = cat == '+' ? J.of(await api.call('/categories', body: {'name': newCat.text.trim()})).s('id') : cat;
          final body = {
            'name': name.text.trim(), 'barcodes': list, 'categoryId': cid.isEmpty ? null : cid, 'unit': unit, 'salePrice': s, 'costPrice': parseNum(cost.text), 'vatRate': parseNum(vat.text) ?? 0,
            'minStock': parseNum(min.text) ?? 0, 'scaleCode': orNull(scale), 'quick': quick, 'storeId': store.s('id'), 'initialStock': p == null ? parseNum(stock.text) : null, 'updatedAt': p?.sn('updatedAt'), 'id': p == null ? key : null,
          };
          if (p == null) {
            final first = session.can('stock.adjust') ? parseNum(stock.text) ?? 0 : 0.0;
            final r = await session.act('Produkt i ri: ${name.text.trim()}', '/products', body, kind: 'new', key: key, queued: () => lan.own({
                  'n': {'id': key, 'name': body['name'], 'barcodes': list, 'categoryId': body['categoryId'], 'category': cats.where((c) => c.s('id') == cid).firstOrNull?.s('name'), 'unit': unit, 'salePrice': s, 'vatRate': body['vatRate'], 'minStock': body['minStock'], 'scaleCode': body['scaleCode'], 'quick': quick},
                  if (first > 0) 's': {store.s('id'): {key: first}},
                }));
            toast(said(r, 'Produkti u shtua.'));
          } else if (!api.online.value) {
            // Pa server ndryshohet vetëm çmimi: ai shkon te pajisjet e tjera, dhe serveri mban më të vonshmin.
            final same = body['name'] == p.s('name') && '${list..sort()}' == '${p.ss('barcodes')..sort()}' && (cid.isEmpty ? null : cid) == p.sn('categoryId') && unit == p.s('unit') && body['vatRate'] == p.n('vatRate') && body['minStock'] == p.n('minStock') && (body['scaleCode'] ?? '') == p.s('scaleCode') && quick == p.b('quick') && (!session.can('products.cost') || (parseNum(cost.text) ?? 0) == p.n('costPrice'));
            if (!same || !priced) throw const Fail('Pa server ndryshohet vetëm çmimi i shitjes. Të tjerat ruhen kur të kthehet lidhja.');
            toast(said(await session.act('Çmimi i «${p.s('name')}»: ${money(s)}', '/products/${p.s('id')}/price', {'salePrice': s}, queued: () => lan.own({'p': {p.s('id'): s}})), 'Çmimi u ndryshua.'));
          } else {
            await api.call('/products/${p.s('id')}', method: 'PUT', body: body);
            toast('Produkti u ruajt.');
          }
          if (m.mounted) Navigator.pop(m);
          done();
          if (p == null) created?.call(key);
        }, extra: p == null ? null : Btn('Fshi', () async {
          if (await ask(m, 'Fshi «${p.s('name')}»', text: 'Produkti hiqet nga arka dhe katalogu. Shitjet e kaluara ruhen.', submit: 'Fshi produktin', onOk: (_) => api.call('/products/${p.s('id')}', method: 'DELETE')) && m.mounted) {
            Navigator.pop(m);
            toast('Produkti u fshi.');
            done();
          }
        }, kind: K.danger), children: [
          Txt('Emri', name, required: true, auto: p == null, max: 160),
          Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Expanded(child: Txt('Barkodi', codes, plain: true, max: 2000, enter: false, hint: 'Disa barkode ndahen me presje')),
            if (isPhoneOs) ...[const SizedBox(width: 8), IcoBtn(LucideIcons.camera, 'Skano', () async {
              final x = await scanOne(m);
              if (x != null && !codes.text.contains(x)) codes.text = codes.text.trim().isEmpty ? x : '${codes.text.trim()}, $x';
            }, boxed: true)],
          ]),
          Half(Sel('Kategoria', cat, [('', 'Pa kategori'), for (final c in cats) (c.s('id'), c.s('name')), ('+', '+ Kategori e re')], (v) => set(() => cat = v))),
          if (cat == '+') Half(Txt('Emri i kategorisë', newCat, required: true)),
          Half(Sel('Njësia', unit, [for (final u in {..._units, unit}) (u, u)], (v) => set(() => unit = v))),
          if (session.can('products.cost')) Half(Txt('Çmimi i blerjes', cost, number: true, dec: 4, placeholder: '0,00', hint: 'Me TVSH', onChanged: (_) => set(() {}))),
          Half(Txt('Çmimi i shitjes', sale, number: true, required: true, placeholder: '0,00', enabled: p == null || priced, hint: s != null && s > 0 && c != null && c > 0 ? 'Marzha ${((1 - c / s) * 100).round()}%' : 'Me TVSH', onChanged: (_) => set(() {}))),
          Half(Txt('TVSH %', vat, number: true, required: true, most: 100)), Half(Txt('Stoku minimal', min, number: true, dec: 3, most: 999999, weight: true, hint: 'Njoftohesh nën këtë sasi')),
          if (p == null && created == null && session.can('stock.adjust')) Half(Txt('Stoku fillestar', stock, number: true, dec: 3, most: 999999, weight: true, placeholder: '0', hint: store.s('name'))),
          Half(Txt('Kodi i peshores', scale, plain: true, max: 5, keyboard: TextInputType.number, hint: 'Vetëm për mallra me peshë')),
          Check('Shfaqe te butonat e shpejtë në arkë (për bukë, perime etj.)', quick, (v) => set(() => quick = v)),
        ]);
      }));
}

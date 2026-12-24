import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/import.dart';
import 'package:marketetos/core/invoice.dart';
import 'package:marketetos/core/pdf.dart';
import 'package:marketetos/core/table.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Fatura PDF dhe lista produktesh me pamje të rastit: kolonat, titujt, numrat dhe stili ndryshojnë çdo herë.
/// Kërkohen gabimet që nuk do t'i vërente askush: shifër e gabuar e shënuar si e saktë.
///   FARA=100 SA=300 flutter test test/skedaret_simulim_test.dart
const _names = ['Coca Cola 1.5L PET', 'Qumësht Vita 1L 3.2%', 'Djathë i bardhë 400g', 'Vaj luledielli 5L', 'Miell tip 500 25kg', 'Ujë Rugove 0.5L', 'Kafe Prince 200g', 'Sheqer kristal 1kg', 'Oriz 1kg', 'Birrë Peja 0.33L', 'Kos natyral 2.8% 500g', 'Vezë M 30 copë', 'Biskota Plazma 300g', 'Çaj mali 20 qese', 'Pelena nr. 4', 'Letër higjienike 10/1', 'Detergjent 3kg', 'Kripë e imët 1kg', 'Suxhuk kosovar 300g', 'Çokollatë 100g'];
double r2(double x) => (x * 100 + 1e-7).round() / 100;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => Directory.systemTemp.path);
  final first = int.parse(Platform.environment['FARA'] ?? '1'), many = int.parse(Platform.environment['SA'] ?? '40');
  String number(double v, bool dot, {int dec = 2, bool group = true}) {
    final p = v.toStringAsFixed(dec).split('.'), whole = group ? p[0].replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]}${dot ? ',' : '.'}') : p[0];
    return dec == 0 ? whole : '$whole${dot ? '.' : ','}${p[1]}';
  }

  test('fatura të rastit', () async {
    final font = pw.Font.ttf(ByteData.sublistView(File('assets/fonts/Inter-Regular.ttf').readAsBytesSync()));
    var rows = 0, good = 0, red = 0, lost = 0, extra = 0, nets = 0, cut = 0;
    final silent = <String>[], poor = <String>[];
    for (var seed = first; seed < first + many; seed++) {
      final r = Random(seed), dot = r.nextInt(4) == 0, dec = [0, 0, 2, 3][r.nextInt(4)], off = r.nextBool(), taxed = r.nextInt(3) == 0, net = taxed || r.nextBool(), wide = r.nextBool();
      T pick<T>(List<T> l) => l[r.nextInt(l.length)];
      final list = [
        for (var i = 0; i < 1 + r.nextInt(35); i++)
          () {
            final q = pick([1.0, 2.0, 3.0, 5.0, 6.0, 10.0, 12.0, 24.0, 48.0, 120.0]) + (dec == 3 && r.nextInt(4) == 0 ? .5 : 0), p = r2(.15 + r.nextDouble() * (r.nextInt(9) == 0 ? 1500 : 14)), d = off ? pick([0.0, 0.0, 5.0, 10.0]) : 0.0, t = pick([8.0, 18.0]);
            return (name: '${pick(_names)}${r.nextInt(3) == 0 ? ' nr$i' : ''}', q: q, p: p, d: d, t: t, v: r2(q * p * (1 - d / 100) * (taxed ? 1 + t / 100 : 1)), code: '${pick(['A', 'K-', ''])}${1000 + r.nextInt(8999)}', bar: '38300010${10000 + r.nextInt(89999)}');
          }(),
      ];
      final columns = <(String, String Function(int), bool)>[
        if (r.nextBool()) (pick(['Nr', 'Nr.', '#']), (i) => '${i + 1}', true),
        if (r.nextInt(3) == 0) (pick(['Shifra', 'Kodi']), (i) => list[i].code, false),
        if (r.nextInt(4) == 0) ('Barkodi', (i) => list[i].bar, false),
        (pick(['Emërtimi', 'Përshkrimi', 'Artikulli', 'Produkti', 'Emri i mallit']), (i) => list[i].name, false),
        if (r.nextInt(3) > 0) (pick(['Njësia', 'Njm', 'Nj.']), (i) => 'copë', false),
        (pick(['Sasia', 'Sas.', 'Qty']), (i) => number(list[i].q, dot, dec: dec), true),
        (net && !taxed ? 'Çmimi pa TVSH' : pick(['Çmimi', 'Cmimi', 'Price']), (i) => number(list[i].p, dot), true),
        if (off) (pick(['Rabati %', 'Rab.', 'Zbritja']), (i) => number(list[i].d, dot, dec: 0), true),
        if (taxed || r.nextInt(3) == 0) ('TVSH %', (i) => number(list[i].t, dot, dec: 0), true),
        (pick(['Vlera', 'Shuma', 'Totali']), (i) => number(list[i].v, dot), true),
      ];
      final sum = list.fold(0.0, (a, x) => a + x.v), d = pw.Document(), size = 7.0 + r.nextInt(4);
      d.addPage(pw.MultiPage(pageFormat: wide ? PdfPageFormat.a4.landscape : PdfPageFormat.a4, theme: pw.ThemeData.withFont(base: font, bold: font), build: (_) => [
            pw.Text('DISTRIBUTORI NR $seed SH.P.K.'), pw.Text('Nr. fiskal: 600${100000 + seed}   tel. 044 ${100 + r.nextInt(899)} 456   Rr. Dëshmorët ${r.nextInt(99)}'), pw.Text('${pick(['Faturë nr.', 'FATURA Nr:', 'Fatura'])} F-$seed'), pw.Text('Data: 19.12.2026'), pw.SizedBox(height: 10),
            pw.TableHelper.fromTextArray(headers: [for (final c in columns) c.$1], data: [for (var i = 0; i < list.length; i++) [for (final c in columns) c.$2(i)]], border: r.nextBool() ? pw.TableBorder.all() : null,
                cellStyle: pw.TextStyle(fontSize: size), headerStyle: pw.TextStyle(fontSize: size), cellAlignments: {for (final (i, c) in columns.indexed) i: c.$3 ? pw.Alignment.centerRight : pw.Alignment.centerLeft}),
            pw.SizedBox(height: 8), pw.Text('Totali: ${number(sum, dot)}'),
          ]));
      final inv = readInvoice(await pdfWords(await d.save()));
      if (Platform.environment['SHIH'] != null) {
        for (final l in lines(await pdfWords(await d.save()))) {
          // ignore: avoid_print
          print('y${l.first.y0.toStringAsFixed(1)} h${l.first.h.toStringAsFixed(1)} ${l.map((w) => '${w.text}@${w.x0.round()}').join(' ')}');
        }
        // ignore: avoid_print
        print([for (final x in inv.rows) '${x.name} ${x.qty} ${x.price} ${x.value} ${x.ok}'].join('\n'));
      }
      rows += list.length;
      final left = [...list];
      var here = 0;
      for (final x in inv.rows) {
        // Emri i prerë nga një kolonë shumë e ngushtë shihet nga njeriu; këtu kërkohen shifrat e gabuara.
        var i = left.indexWhere((w) => w.name == x.name && (w.v == x.value || w.q == x.qty));
        if (i < 0 && (i = left.indexWhere((w) => x.name.length > 3 && w.name.startsWith(x.name) && w.v == x.value && w.q == x.qty)) >= 0) cut++;
        final w = i < 0 ? null : left.removeAt(i);
        if (w == null) {
          extra++;
          if (x.ok) silent.add('fara $seed: rresht i panjohur ${x.name} ${x.qty} ${x.price} ${x.value}');
          continue;
        }
        final right = x.qty == w.q && x.value == w.v && ((x.price ?? 0) * (1 - x.off / 100) - w.p * (1 - w.d / 100)).abs() < .0051;
        if (!x.ok) red++;
        if (x.ok && right) {
          good++;
          here++;
        }
        if (x.ok && !right) silent.add('fara $seed: ${x.name} ${x.qty} ${x.price} -${x.off}% ${x.value} <> ${w.q} ${w.p} -${w.d}% ${w.v} (${[for (final c in columns) c.$1].join(' | ')})');
      }
      lost += left.length;
      if (here < list.length * .8) poor.add('fara $seed: $here/${list.length} (${[for (final c in columns) c.$1].join(' | ')}) dec=$dec dot=$dot size=$size wide=$wide');
      if (net == inv.net || !net && !inv.net) nets++;
    }
    // ignore: avoid_print
    print('$many fatura, $rows rreshta: $good të saktë, $red të kuq, $lost mungojnë, $extra të tepërt, $cut emra të prerë, TVSH-ja e kuptuar te $nets\nPA U VËRE: ${silent.length}\n${silent.take(12).join('\n')}\nTË DOBËTA: ${poor.length}\n${poor.take(12).join('\n')}');
    expect(silent, isEmpty);
    expect(good / rows, greaterThan(.97));
  }, timeout: const Timeout(Duration(minutes: 8)));

  test('lista produktesh të rastit', () {
    final wrong = <String>[];
    var rows = 0, asked = 0;
    for (var seed = first; seed < first + many * 5; seed++) {
      final r = Random(seed), dot = r.nextBool(), group = r.nextInt(3) == 0;
      T pick<T>(List<T> l) => l[r.nextInt(l.length)];
      final list = [for (var i = 0; i < 3 + r.nextInt(60); i++) (name: '${pick(_names)} v$i', bar: '38300010${(10000 + i * 7 + seed).toString().padLeft(5, '0')}', sale: r2(.2 + r.nextDouble() * (r.nextInt(8) == 0 ? 3000 : 20)), cost: r2(.1 + r.nextDouble() * 10), stock: r.nextInt(200), cat: pick(['Pije', 'Bulmet', 'Ushqimore']))];
      final fields = <(String, String?, String Function(int))>[
        (pick(['Emri', 'Emërtimi', 'Artikulli', 'Përshkrimi', 'Product name']), 'name', (i) => list[i].name),
        (pick(['Barkodi', 'Barcode', 'EAN', 'Bar kod']), 'barcode', (i) => list[i].bar),
        (pick(['Çmimi i shitjes', 'Çmimi shitës', 'Cm. shitjes', 'Sale price', 'Çmimi']), 'salePrice', (i) => number(list[i].sale, dot, group: group)),
        if (r.nextBool()) (pick(['Çmimi i blerjes', 'Kosto', 'Çmimi furnizues']), 'costPrice', (i) => number(list[i].cost, dot, group: group)),
        if (r.nextBool()) (pick(['Stoku', 'Gjendja', 'Sasia']), 'stock', (i) => '${list[i].stock}'),
        if (r.nextBool()) (pick(['Kategoria', 'Grupi']), 'category', (i) => list[i].cat),
        if (r.nextBool()) (pick(['Shifra', 'ID', 'Kodi']), null, (i) => '${100 + i}'),
        if (r.nextInt(3) == 0) ('Vlera totale', null, (i) => number(list[i].sale * list[i].stock, dot, group: group)),
      ]..shuffle(r);
      final sep = pick([';', '\t', '|', ',']), junk = r.nextInt(4);
      String cell(String s) => s.contains(sep) || r.nextInt(6) == 0 ? '"${s.replaceAll('"', '""')}"' : s;
      final text = [
        for (var i = 0; i < junk; i++) pick(['Programi XY v2.1', 'Raporti i artikujve${sep}21.12.2026', '', 'Dyqani: Prova']),
        fields.map((f) => f.$1).join(sep), for (var i = 0; i < list.length; i++) fields.map((f) => cell(f.$3(i))).join(sep), if (r.nextBool()) 'TOTALI$sep${list.length}',
      ].join(pick(['\n', '\r\n']));
      final s = readTables(Uint8List.fromList(utf8.encode(text))).first, m = guess(s);
      if (usesDot(s, m) == null) {
        asked++;
        m.dot = dot;
      }
      final got = readImport(s, m, const [], vat: 18), has = {for (final f in fields) f.$2};
      rows += list.length;
      for (final (i, w) in list.indexed) {
        final d = got.lines.elementAtOrNull(i)?.data;
        final ok = d != null && d['name'] == w.name && (d['barcodes'] as List).join() == w.bar && d['salePrice'] == w.sale && (!has.contains('costPrice') || d['costPrice'] == w.cost) && (!has.contains('stock') || d['stock'] == w.stock) && (!has.contains('category') || d['category'] == w.cat);
        if (!ok) {
          wrong.add('fara $seed rreshti $i: $w <> $d\n   ${fields.map((f) => f.$1).join(' | ')} ndarësi «$sep» pika=$dot mijëshe=$group ${m.json()}');
          break;
        }
      }
    }
    // ignore: avoid_print
    print('${many * 5} lista, $rows rreshta, $asked me pyetje për pikën, ${wrong.length} të gabuara\n${wrong.take(8).join('\n')}');
    expect(wrong, isEmpty);
  });
}

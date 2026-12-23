// Matja e leximit mbi një dosje faturash me përgjigjen e saktë. Nuk ekzekutohet me provat e tjera:
//   FATURA=/dosja LD_LIBRARY_PATH=<onnxruntime_v2>/linux flutter test test/fatura_masa.dart
// Dosja: 0.json me rreshtat e saktë, 0_mire.jpg, 0_keqe.jpg … Fjalët e lexuara ruhen te 0_mire.jpg.txt; pa CACHE lexohen përsëri.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/invoice.dart';
import 'package:marketetos/core/ocr.dart';

void main() {
  final dir = Platform.environment['FATURA'], part = int.parse(Platform.environment['PART'] ?? '0'), of = int.parse(Platform.environment['OF'] ?? '1');
  test('matja', () async {
    final model = OcrModel(File('assets/ocr/det.onnx').readAsBytesSync(), File('assets/ocr/rec.onnx').readAsBytesSync(), File('assets/ocr/shkronjat.txt').readAsStringSync());
    final files = Directory(dir!).listSync().whereType<File>().where((f) => RegExp(r'\d_\w+\.(jpg|png)$').hasMatch(f.path)).toList()..sort((a, b) => a.path.compareTo(b.path));
    for (final (i, f) in files.indexed) {
      if (i % of != part) continue;
      final name = f.uri.pathSegments.last, truth = jsonDecode(File('$dir/${name.split('_').first}.json').readAsStringSync()) as Map, cache = File('${f.path}.txt');
      final t = Stopwatch()..start();
      List<Word> words;
      var sure = 0.0;
      if (Platform.environment['CACHE'] != null && cache.existsSync()) {
        final l = cache.readAsLinesSync();
        sure = double.parse(l.first);
        words = [for (final x in l.skip(1)) () {
          final d = jsonDecode(x) as List;
          return Word(d[0] as String, d[1] as double, d[2] as double, d[3] as double, d[4] as double, d[5] as double);
        }()];
      } else {
        final r = await readPhoto(model, f.readAsBytesSync());
        (words, sure) = (r.words, r.sure);
        cache.writeAsStringSync(['$sure', for (final w in words) jsonEncode([w.text, w.x0, w.y0, w.x1, w.y1, w.h])].join('\n'));
      }
      final ms = t.elapsedMilliseconds, inv = readInvoice(words), want = (truth['rows'] as List).cast<Map>(), used = <int>{};
      var good = 0, red = 0, wrong = 0, names = 0;
      final why = <String>[];
      for (final r in inv.rows) {
        var best = -1, top = .3;
        for (final (k, w) in want.indexed) {
          final a = alike(r.name, w['name'] as String);
          if (!used.contains(k) && a > top) (best, top) = (k, a);
        }
        final w = best < 0 ? null : want[best];
        if (w != null) used.add(best);
        // Çmimi para ose pas rabatit është njësoj, kur kostoja e një njësie del e saktë.
        final right = w != null && r.qty == w['q'] && r.value == w['v'] && ((r.price ?? 0) * (1 - r.off / 100) - (w['p'] as num) * (1 - (w['r'] as num) / 100)).abs() < .0051;
        if (w != null && r.name == w['name']) names++;
        r.ok ? (right ? good++ : wrong++) : red++;
        if (r.ok && !right || Platform.environment['ALL'] != null && !r.ok) why.add('     ${r.ok ? 'GABIM' : 'kuq'} ${r.name} | ${r.qty} ${r.price} ${r.off} ${r.vat} ${r.value} ${r.guessed} <> $w');
      }
      // ignore: avoid_print
      print('$name sigurt=${sure.toStringAsFixed(2)} ${ms}ms rreshta=${used.length}/${want.length} sakte=$good kuq=$red GABIM=$wrong emra=$names total=${inv.total == truth['total']} mbledh=${inv.adds} nr=${inv.number} ${inv.date} ${inv.due} net=${inv.net}\n${why.join('\n')}');
    }
    // ignore: avoid_print
    print('memoria ${ProcessInfo.maxRss ~/ 1048576} MB');
  }, timeout: const Timeout(Duration(minutes: 15)), skip: dir == null ? 'Vendosni FATURA' : false);
}

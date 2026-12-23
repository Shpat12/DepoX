import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdfrx/pdfrx.dart';

import 'api.dart' show Fail;
import 'invoice.dart' show Word;

const _pages = 12;

/// Fjalët e një PDF-je që ka tekst brenda; bosh kur faqet janë vetëm foto. Punon në pajisje, pa internet.
Future<List<Word>> pdfWords(Uint8List bytes) => _open(bytes, (d) async {
      final out = <Word>[];
      for (final (i, p) in d.pages.take(_pages).indexed) {
        final t = await p.loadText();
        if (t == null) continue;
        var from = -1;
        void word(int to) {
          if (from >= 0 && to > from) {
            final r = t.charRects.sublist(from, to).where((r) => r.right > r.left).toList();
            if (r.isNotEmpty) {
              final top = r.map((r) => r.top).reduce(max), bottom = r.map((r) => r.bottom).reduce(min), y = p.height - (top + bottom) / 2;
              out.add(Word(t.fullText.substring(from, to), r.map((r) => r.left).reduce(min), y, r.map((r) => r.right).reduce(max), y, max(4, (top - bottom) * 1.25), page: i));
            }
          }
          from = -1;
        }

        for (var k = 0; k < t.fullText.length && k < t.charRects.length; k++) {
          final c = t.charRects[k];
          if (t.fullText[k].trim().isEmpty) {
            word(k);
            continue;
          }
          if (from >= 0 && k > 0) {
            // Disa programe nuk shkruajnë hapësira: fjalën e ndan largësia ose rreshti tjetër.
            final b = t.charRects[k - 1], h = [for (final r in t.charRects.sublist(from, k + 1)) r.top - r.bottom].fold(3.0, max);
            if (c.left - b.right > h * .45 || c.left < b.left - h || (c.top < b.bottom - h * .3 || c.bottom > b.top + h * .3)) word(k);
          }
          if (from < 0) from = k;
        }
        word(min(t.fullText.length, t.charRects.length));
      }
      return out;
    });

/// Faqet si foto, për PDF-të e skanuara.
Future<List<Uint8List>> pdfPhotos(Uint8List bytes) => _open(bytes, (d) async {
      final out = <Uint8List>[];
      for (final p in d.pages.take(_pages)) {
        final k = 2200 / max(p.width, p.height), r = await p.render(fullWidth: p.width * k, fullHeight: p.height * k, backgroundColor: 0xffffffff);
        if (r == null) continue;
        out.add(img.encodeJpg(img.Image.fromBytes(width: r.width, height: r.height, bytes: r.pixels.buffer, bytesOffset: r.pixels.offsetInBytes, order: img.ChannelOrder.bgra, numChannels: 4), quality: 92));
        r.dispose();
      }
      return out;
    });

Future<T> _open<T>(Uint8List bytes, Future<T> Function(PdfDocument) f) async {
  await pdfrxFlutterInitialize();
  final PdfDocument d;
  try {
    d = await PdfDocument.openData(bytes);
  } on Exception catch (e) {
    throw Fail('$e'.toLowerCase().contains('password') ? 'PDF-ja është e mbyllur me fjalëkalim.' : 'PDF-ja nuk u hap: skedari është i prishur.');
  }
  try {
    return await f(d);
  } finally {
    await d.dispose();
  }
}

import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

import 'api.dart' show Fail;

/// Logoja e faturës: çdo foto bëhet PNG bardhë e zi mbi sfond të bardhë, deri 384×220 pika, pa skaje bosh.
Future<Uint8List> makeLogo(Uint8List file) async {
  final ui.Image pic;
  try {
    final codec = await ui.instantiateImageCodecWithSize(await ui.ImmutableBuffer.fromUint8List(file), getTargetSize: (w, h) {
      final k = min(1.0, 1200 / max(w, h));
      return ui.TargetImageSize(width: max(1, (w * k).round()), height: max(1, (h * k).round()));
    });
    pic = (await codec.getNextFrame()).image;
    codec.dispose();
  } catch (_) {
    throw const Fail('Fotoja nuk u hap. Provoni një PNG ose JPG tjetër.');
  }
  final w = pic.width, h = pic.height, raw = (await pic.toByteData())!;
  pic.dispose();
  return Isolate.run(() {
    var p = img.Image(width: w, height: h, numChannels: 1);
    // Pjesët e tejdukshme bëhen të bardha. Bajtët janë të shumëzuar me tejdukshmërinë, prandaj sfondi vetëm shtohet.
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = (y * w + x) * 4, a = raw.getUint8(i + 3);
        p.setPixelR(x, y, min(255, (raw.getUint8(i) * .299 + raw.getUint8(i + 1) * .587 + raw.getUint8(i + 2) * .114 + 255 - a).round()));
      }
    }
    var x0 = w, x1 = -1, y0 = h, y1 = -1;
    for (final q in p) {
      if (q.r < 245) {
        x0 = min(x0, q.x);
        x1 = max(x1, q.x);
        y0 = min(y0, q.y);
        y1 = max(y1, q.y);
      }
    }
    if (x1 < 0) throw const Fail('Fotoja është krejt e bardhë: në letër nuk do të shihej asgjë.');
    p = img.copyCrop(p, x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1);
    final k = min(384 / p.width, 220 / p.height);
    if (k < 1) p = img.copyResize(p, width: max(8, (p.width * k).round()), height: max(8, (p.height * k).round()), interpolation: img.Interpolation.average);
    if (p.width < 8 || p.height < 8) p = img.copyExpandCanvas(p, newWidth: max(8, p.width), newHeight: max(8, p.height), backgroundColor: img.ColorUint8.rgb(255, 255, 255));
    return img.encodePng(p);
  });
}

/// Rreshtat e pikave për printerin termik (ESC/POS «GS v 0»): hija bëhet me pika të shpërndara.
Uint8List logoRaster(Uint8List png, int dots) {
  var p = img.decodePng(png)!;
  if (p.width > dots) p = img.copyResize(p, width: dots, interpolation: img.Interpolation.average);
  final w = p.width, h = p.height, row = (w + 7) ~/ 8, v = [for (final q in p) q.luminance.toDouble()], bits = Uint8List(row * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x, black = v[i] < 128, e = v[i] - (black ? 0 : 255);
      if (black) bits[y * row + x ~/ 8] |= 128 >> (x % 8);
      if (x + 1 < w) v[i + 1] += e * 7 / 16;
      if (y + 1 < h) {
        if (x > 0) v[i + w - 1] += e * 3 / 16;
        v[i + w] += e * 5 / 16;
        if (x + 1 < w) v[i + w + 1] += e / 16;
      }
    }
  }
  return Uint8List.fromList([0x1D, 0x76, 0x30, 0, row & 255, row >> 8, h & 255, h >> 8, ...bits]);
}

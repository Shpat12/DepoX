import 'dart:ffi';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:image/image.dart' as img;
import 'package:onnxruntime_v2/onnxruntime_v2.dart';
// ignore: implementation_imports
import 'package:onnxruntime_v2/src/bindings/onnxruntime_bindings_generated.dart' as ort;

import 'invoice.dart' show Word;

/// Shkronjat e një fotoje, të lexuara në vetë pajisjen: PP-OCRv6 tiny (Apache 2.0), 6 MB.
/// Modeli i parë gjen ku ka tekst, i dyti e lexon secilin rresht. Të dy ngarkohen vetëm gjatë leximit.
class OcrModel {
  const OcrModel(this.find, this.read, this.letters);
  final Uint8List find, read;
  final String letters;
}

typedef OcrPage = ({List<Word> words, double sure, int width, int height, Uint8List picture});

/// Foto → fjalë. Puna bëhet veçmas, që arka të mos ngrijë; memoria lirohet në fund.
Future<OcrPage> readPhoto(OcrModel m, Uint8List photo, {int threads = 2}) => Isolate.run(() => _photo(m, photo, threads));

OcrPage _photo(OcrModel m, Uint8List photo, int threads) {
  final raw = img.decodeImage(photo);
  if (raw == null) throw const FormatException('foto');
  var pic = img.bakeOrientation(raw);
  final k = 2300 / max(pic.width, pic.height);
  if (k < 1 || k > 1.6) pic = img.copyResize(pic, width: (pic.width * min(k, 1.6)).round(), interpolation: k < 1 ? img.Interpolation.average : img.Interpolation.cubic);
  pic = pic.convert(numChannels: 3);
  OrtEnv.instance.init();
  final o = OrtSessionOptions()
    ..setIntraOpNumThreads(threads)
    ..setInterOpNumThreads(1);
  final find = OrtSession.fromBuffer(m.find, o), read = OrtSession.fromBuffer(m.read, o);
  try {
    final letters = ['', ...m.letters.split('\n').map((l) => l.replaceAll('\r', '')), ' '];
    if (letters[letters.length - 2].isEmpty) letters.removeAt(letters.length - 2);
    var r = _page(find, read, letters, pic);
    // Fletë e fotografuar anash ose kokëposhtë: pjesët dalin të larta, ose shkronjat nuk njihen.
    if (r.tall) {
      final a = img.copyRotate(pic, angle: 90), b = _page(find, read, letters, a);
      if (b.sure < .85) {
        final c = img.copyRotate(pic, angle: 270), d = _page(find, read, letters, c);
        if (d.sure > b.sure) (pic, r) = (c, d);
      }
      if (r.tall) (pic, r) = (a, b);
    } else if (r.sure < .7 && r.words.length > 10) {
      final a = img.copyRotate(pic, angle: 180), b = _page(find, read, letters, a);
      if (b.sure > r.sure + .1) (pic, r) = (a, b);
    }
    return (words: r.words, sure: r.sure, width: pic.width, height: pic.height, picture: img.encodeJpg(pic, quality: 80));
  } finally {
    find.release();
    read.release();
    o.release();
  }
}

/// Dalja e modelit si një listë e vetme, pa kopjuar çdo numër veç e veç.
(Float32List, List<int>) _run(OrtSession s, Float32List input, List<int> shape) {
  final x = OrtValueTensor.createTensorWithDataList(input, shape), opt = OrtRunOptions();
  final out = s.run(opt, {'x': x}).first! as OrtValueTensor;
  final api = OrtEnv.instance.ortApiPtr.ref, p = calloc<Pointer<Void>>(), info = calloc<Pointer<ort.OrtTensorTypeAndShapeInfo>>(), n = calloc<Size>();
  try {
    final v = Pointer<ort.OrtValue>.fromAddress(out.address);
    api.GetTensorMutableData.asFunction<ort.OrtStatusPtr Function(Pointer<ort.OrtValue>, Pointer<Pointer<Void>>)>()(v, p);
    api.GetTensorTypeAndShape.asFunction<ort.OrtStatusPtr Function(Pointer<ort.OrtValue>, Pointer<Pointer<ort.OrtTensorTypeAndShapeInfo>>)>()(v, info);
    api.GetDimensionsCount.asFunction<ort.OrtStatusPtr Function(Pointer<ort.OrtTensorTypeAndShapeInfo>, Pointer<Size>)>()(info.value, n);
    final dims = calloc<Int64>(n.value);
    api.GetDimensions.asFunction<ort.OrtStatusPtr Function(Pointer<ort.OrtTensorTypeAndShapeInfo>, Pointer<Int64>, int)>()(info.value, dims, n.value);
    final d = [for (var i = 0; i < n.value; i++) dims[i]];
    calloc.free(dims);
    api.ReleaseTensorTypeAndShapeInfo.asFunction<void Function(Pointer<ort.OrtTensorTypeAndShapeInfo>)>()(info.value);
    return (Float32List.fromList(p.value.cast<Float>().asTypedList(d.fold(1, (a, b) => a * b))), d);
  } finally {
    calloc
      ..free(p)
      ..free(info)
      ..free(n);
    x.release();
    out.release();
    opt.release();
  }
}

/// Shkronja të ngjashme që shqipja nuk i ka.
const _ours = {'ě': 'ë', 'ē': 'ë', 'ĕ': 'ë', 'ė': 'ë', 'Ě': 'Ë', 'Ē': 'Ë', 'ć': 'ç', 'č': 'ç', 'Ć': 'Ç', 'Č': 'Ç', 'θ': '0', '，': ',', '．': '.'};

/// Një drejtkëndësh i pjerrët: qendra, gjysma e gjatësisë dhe e lartësisë, këndi.
typedef _Box = ({double x, double y, double w, double h, double a});

({List<Word> words, double sure, bool tall}) _page(OrtSession find, OrtSession read, List<String> letters, img.Image pic) {
  final boxes = _boxes(find, pic), tall = boxes.where((b) => b.h > b.w * 1.6).length > boxes.length * .5 && boxes.length > 5;
  if (tall) return (words: const [], sure: 0, tall: true);
  final words = <Word>[];
  var sure = 0.0, n = 0;
  // Pjesët me gjatësi të ngjashme lexohen bashkë.
  boxes.sort((a, b) => (a.w / a.h).compareTo(b.w / b.h));
  for (var i = 0; i < boxes.length;) {
    final part = boxes.sublist(i, min(i + 6, boxes.length));
    i += part.length;
    final widths = [for (final b in part) max(16, (48 * b.w / b.h).ceil())], w = ((widths.reduce(max) + 7) ~/ 8 * 8).clamp(32, 3200);
    final data = Float32List(part.length * 3 * 48 * w);
    for (final (k, b) in part.indexed) {
      _strip(pic, b, min(widths[k], w), w, data, k * 3 * 48 * w);
    }
    final (out, [_, steps, classes]) = _run(read, data, [part.length, 3, 48, w]);
    for (final (k, b) in part.indexed) {
      final real = min(widths[k], w), perStep = w / steps;
      var last = 0, text = StringBuffer(), from = 0.0, to = 0.0, conf = 0.0, chars = 0;
      void word() {
        if (text.isNotEmpty) {
          // Vendi i fjalës brenda pjesës, i kthyer te fotoja.
          final a = (from / real - .5) * 2 * b.w, z = (min(to, real.toDouble()) / real - .5) * 2 * b.w, c = cos(b.a), s = sin(b.a);
          words.add(Word('$text', b.x + a * c, b.y + a * s, b.x + z * c, b.y + z * s, b.h * 2, sure: conf / chars));
          sure += conf;
          n += chars;
        }
        text = StringBuffer();
        conf = 0;
        chars = 0;
      }

      for (var t = 0; t < steps; t++) {
        final at = (k * steps + t) * classes;
        var best = 0, top = out[at];
        for (var c = 1; c < classes; c++) {
          if (out[at + c] > top) (best, top) = (c, out[at + c]);
        }
        if (best != 0 && best != last) {
          final ch = letters[best];
          if (ch.trim().isEmpty) {
            word();
          } else {
            if (text.isEmpty) from = t * perStep;
            text.write(_ours[ch] ?? ch);
            conf += top;
            chars++;
          }
        }
        if (best != 0) to = (t + 1) * perStep;
        last = best;
      }
      word();
    }
  }
  return (words: words, sure: n == 0 ? 0 : sure / n, tall: false);
}

/// Gjetja e tekstit bëhet mbi një foto më të vogël: aty shkon pothuajse e gjithë memoria. Leximi përdor foton e plotë.
const _findSize = 1600;

List<_Box> _boxes(OrtSession find, img.Image full) {
  final k = min(1.0, _findSize / max(full.width, full.height)), pic = k == 1 ? full : img.copyResize(full, width: (full.width * k).round(), interpolation: img.Interpolation.average);
  final w = (pic.width / 32).ceil() * 32, h = (pic.height / 32).ceil() * 32, data = Float32List(3 * w * h);
  final px = pic.toUint8List(), stride = pic.width * 3;
  const mean = [.406, .456, .485], std = [.225, .224, .229]; // BGR
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = y < pic.height && x < pic.width ? y * stride + x * 3 : -1;
      for (var c = 0; c < 3; c++) {
        data[c * w * h + y * w + x] = ((p < 0 ? 0 : px[p + 2 - c]) / 255 - mean[c]) / std[c];
      }
    }
  }
  final (map, _) = _run(find, data, [1, 3, h, w]);
  final seen = Uint8List(w * h), out = <_Box>[], stack = <int>[];
  for (var s = 0; s < map.length; s++) {
    if (seen[s] != 0 || map[s] < .25) continue;
    // Një njollë teksti: skajet e saj për çdo rresht dhe besueshmëria mesatare.
    final left = <int, int>{}, right = <int, int>{};
    var n = 0, sum = 0.0;
    stack.add(s);
    seen[s] = 1;
    while (stack.isNotEmpty) {
      final p = stack.removeLast(), x = p % w, y = p ~/ w;
      n++;
      sum += map[p];
      left[y] = min(left[y] ?? x, x);
      right[y] = max(right[y] ?? x, x);
      for (final q in [if (x > 0) p - 1, if (x < w - 1) p + 1, if (y > 0) p - w, if (y < h - 1) p + w]) {
        if (seen[q] == 0 && map[q] >= .25) {
          seen[q] = 1;
          stack.add(q);
        }
      }
    }
    if (n < 8 || sum / n < .4) continue;
    final b = _smallest([for (final y in left.keys) ...[(left[y]!.toDouble(), y.toDouble()), (right[y]! + 1.0, y.toDouble()), (left[y]!.toDouble(), y + 1.0), (right[y]! + 1.0, y + 1.0)]]);
    // Modeli e shënon vetëm bërthamën e shkronjave: kutia zgjerohet.
    final grow = b.w * b.h * 4 * 1.5 / ((b.w + b.h) * 4);
    if (b.h * 2 < 3) continue;
    out.add((x: b.x / k, y: b.y / k, w: (b.w + grow) / k, h: (b.h + grow) / k, a: b.a));
  }
  return out;
}

/// Drejtkëndëshi më i vogël rreth pikave, me anën e gjatë pothuajse horizontale.
_Box _smallest(List<(double, double)> pts) {
  pts.sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
  double cross((double, double) o, (double, double) a, (double, double) b) => (a.$1 - o.$1) * (b.$2 - o.$2) - (a.$2 - o.$2) * (b.$1 - o.$1);
  List<(double, double)> half(Iterable<(double, double)> l) {
    final r = <(double, double)>[];
    for (final p in l) {
      while (r.length > 1 && cross(r[r.length - 2], r.last, p) <= 0) {
        r.removeLast();
      }
      r.add(p);
    }
    return r..removeLast();
  }

  final hull = [...half(pts), ...half(pts.reversed)];
  _Box? best;
  for (var i = 0; i < hull.length; i++) {
    final p = hull[i], q = hull[(i + 1) % hull.length];
    var a = atan2(q.$2 - p.$2, q.$1 - p.$1);
    while (a > pi / 4) {
      a -= pi / 2;
    }
    while (a <= -pi / 4) {
      a += pi / 2;
    }
    final c = cos(a), s = sin(a);
    var x0 = double.infinity, x1 = -double.infinity, y0 = x0, y1 = x1;
    for (final (x, y) in hull) {
      final u = x * c + y * s, v = y * c - x * s;
      x0 = min(x0, u);
      x1 = max(x1, u);
      y0 = min(y0, v);
      y1 = max(y1, v);
    }
    final w = (x1 - x0) / 2, h = (y1 - y0) / 2, u = (x0 + x1) / 2, v = (y0 + y1) / 2;
    if (best == null || w * h < best.w * best.h) best = (x: u * c - v * s, y: u * s + v * c, w: w, h: h, a: a);
  }
  return best!;
}

/// Pret pjesën e pjerrët dhe e shtrin në një shirit 48 pika të lartë.
void _strip(img.Image pic, _Box b, int width, int row, Float32List out, int at) {
  final px = pic.toUint8List(), pw = pic.width, ph = pic.height, c = cos(b.a), s = sin(b.a);
  for (var y = 0; y < 48; y++) {
    final v = ((y + .5) / 48 - .5) * 2 * b.h;
    for (var x = 0; x < width; x++) {
      final u = ((x + .5) / width - .5) * 2 * b.w, fx = (b.x + u * c - v * s - .5).clamp(0.0, pw - 1.001), fy = (b.y + u * s + v * c - .5).clamp(0.0, ph - 1.001);
      final x0 = fx.toInt(), y0 = fy.toInt(), dx = fx - x0, dy = fy - y0, p = (y0 * pw + x0) * 3, q = p + pw * 3;
      for (var k = 0; k < 3; k++) {
        final n = 2 - k, g = (px[p + n] * (1 - dx) + px[p + 3 + n] * dx) * (1 - dy) + (px[q + n] * (1 - dx) + px[q + 3 + n] * dx) * dy;
        out[at + k * 48 * row + y * row + x] = g / 127.5 - 1;
      }
    }
  }
}

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

import 'api.dart';
import 'invoice.dart' show Word;
import 'lan.dart';
import 'local.dart';
import 'ocr.dart';

/// Kush e lexon foton e faturës: vetë pajisja; kur ajo nuk mundet, një pajisje tjetër e marketit; pastaj serveri.

/// Memoria e lirë që duhet për një lexim: modeli 260 MB, fotoja, dhe hapësirë që telefoni të mos e mbyllë aplikacionin.
const needed = 500;

final class _Status extends Struct {
  @Uint32()
  external int length, load;
  @Uint64()
  external int total, free, totalPage, freePage, totalVirtual, freeVirtual, extended;
}

/// Memoria e lirë në MB; null kur pajisja nuk e tregon (iPhone, Mac).
int? freeMemory() {
  try {
    if (Platform.isAndroid || Platform.isLinux) {
      final m = RegExp(r'MemAvailable:\s+(\d+)').firstMatch(File('/proc/meminfo').readAsStringSync());
      return m == null ? null : int.parse(m[1]!) ~/ 1024;
    }
    if (Platform.isWindows) {
      final s = calloc<_Status>();
      try {
        s.ref.length = sizeOf<_Status>();
        final ok = DynamicLibrary.open('kernel32.dll').lookupFunction<Int32 Function(Pointer<_Status>), int Function(Pointer<_Status>)>('GlobalMemoryStatusEx')(s);
        return ok == 0 ? null : s.ref.free >> 20;
      } finally {
        calloc.free(s);
      }
    }
  } catch (_) {
    // Pa këtë shifër leximi provohet drejtpërdrejt.
  }
  return null;
}

Map<String, dynamic> packPage(OcrPage p) => {
      'words': [for (final w in p.words) [w.text, w.x0, w.y0, w.x1, w.y1, w.h, w.sure]], 'sure': p.sure, 'width': p.width, 'height': p.height, 'picture': base64Encode(p.picture),
    };

OcrPage unpackPage(Map<dynamic, dynamic> m) {
  double n(Object? v) => (v as num).toDouble();
  return (
    words: [for (final w in (m['words'] as List).cast<List<dynamic>>()) Word(w[0] as String, n(w[1]), n(w[2]), n(w[3]), n(w[4]), n(w[5]), sure: n(w[6]))],
    sure: n(m['sure']), width: (m['width'] as num).toInt(), height: (m['height'] as num).toInt(), picture: base64Decode(m['picture'] as String),
  );
}

/// Fotoja e drejtuar dhe e zvogëluar për rrugë: JPG deri 2300 pika, zakonisht nën 1 MB.
Future<Uint8List> lighter(Uint8List photo) async {
  final ui.Image pic;
  try {
    final codec = await ui.instantiateImageCodecWithSize(await ui.ImmutableBuffer.fromUint8List(photo), getTargetSize: (w, h) {
      final k = min(1.0, 2300 / max(w, h));
      return ui.TargetImageSize(width: (w * k).round(), height: (h * k).round());
    });
    pic = (await codec.getNextFrame()).image;
    codec.dispose();
  } catch (_) {
    throw const FormatException('foto');
  }
  final w = pic.width, h = pic.height, raw = (await pic.toByteData())!;
  pic.dispose();
  return Isolate.run(() {
    final p = img.Image.fromBytes(width: w, height: h, bytes: raw.buffer, numChannels: 4);
    var out = img.encodeJpg(p, quality: 88);
    for (var q = 70; out.length > 2500000 && q > 20; q -= 20) {
      out = img.encodeJpg(p, quality: q);
    }
    return out;
  });
}

typedef Reader = Future<OcrPage> Function(Uint8List photo);

class PhotoReader {
  PhotoReader(this.local, this.api, this.lan) {
    lan.reader = _forOther;
  }
  final Local local;
  final Api api;
  final Lan lan;

  /// Provat i zëvendësojnë.
  int? Function() memory = freeMemory;
  Reader read = _own;
  Duration patience = const Duration(seconds: 45);

  static Future<OcrPage> _own(Uint8List photo) async => readPhoto(
        OcrModel((await rootBundle.load('assets/ocr/det.onnx')).buffer.asUint8List(), (await rootBundle.load('assets/ocr/rec.onnx')).buffer.asUint8List(), await rootBundle.loadString('assets/ocr/shkronjat.txt', cache: false)),
        photo,
      );

  bool get _low => (memory() ?? needed) < needed;

  /// Një lexim njëherësh: dy bashkë do ta dyfishonin memorien.
  bool _busy = false;
  Future<OcrPage> _here(Uint8List photo) async {
    _busy = true;
    try {
      return await read(photo);
    } finally {
      _busy = false;
    }
  }

  /// Një pajisje tjetër e marketit kërkon ndihmë. Fotoja nuk ruhet.
  Future<Map<String, dynamic>?> _forOther(Uint8List photo) async => _busy || _low ? null : packPage(await _here(photo));

  /// A u mbyll aplikacioni gjatë një leximi të mëparshëm? Atëherë kjo pajisje nuk provon më e para.
  bool get weak => local.flag('ocrWeak') || local.flag('ocrRunning');
  void forget() {
    local
      ..setFlag('ocrWeak', false)
      ..setFlag('ocrRunning', false);
  }

  /// [say] tregon kush po lexon. [FormatException] kur skedari nuk është foto; [Fail] kur nuk mundet askush.
  Future<({OcrPage page, String by})> call(Uint8List photo, void Function(String) say) async {
    if (local.flag('ocrRunning')) {
      local
        ..setFlag('ocrWeak', true)
        ..setFlag('ocrRunning', false);
    }
    final low = _low;
    Future<OcrPage>? mine;
    Future<OcrPage> start() {
      local.setFlag('ocrRunning', true);
      return mine = _here(photo).whenComplete(() => local.setFlag('ocrRunning', false));
    }

    if (!low && !weak && !_busy) {
      try {
        return (page: await start().timeout(patience), by: '');
      } on FormatException {
        rethrow;
      } catch (_) {
        // Memoria, modeli ose koha: provohet dikush tjetër.
      }
    }
    final small = await lighter(photo);
    for (final p in lan.helpers) {
      say('Kjo pajisje nuk mundet vetë. Po e lexon «${p.name}»…');
      if (await lan.askRead(p, small) case final m?) return (page: unpackPage(m), by: p.name);
    }
    String? why;
    if (api.online.value) {
      say('Kjo pajisje nuk mundet vetë. Po e lexon serveri…');
      try {
        return (page: unpackPage(await api.photo('/supply/read', small) as Map), by: 'serveri');
      } on ApiError catch (e) {
        if (e.status == 429 || e.status == 507) why = e.message;
      } on NetworkError {
        // Mbetet vetë pajisja.
      }
    }
    // Askush tjetër: nëse memoria mjafton, provohet këtu, ose pritet leximi që po vazhdon.
    if (!low && (mine == null || _busy)) {
      say('Po lexohet fatura në këtë pajisje…');
      try {
        return (page: await (mine ?? start()), by: '');
      } on FormatException {
        rethrow;
      } catch (_) {}
    }
    throw Fail('${low ? 'Kjo pajisje nuk ka memorie të lirë për ta lexuar foton' : 'Kjo pajisje nuk e lexoi dot foton'}. ${why ?? 'Nuk u gjet as pajisje tjetër në rrjet, as serveri.'} Mbyllni aplikacionet e tjera dhe provoni përsëri, ose shkruani mallin me dorë.');
  }
}

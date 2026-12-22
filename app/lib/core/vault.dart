import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:pointycastle/export.dart';
import 'package:uuid/uuid.dart';

/// Çelësi i kësaj pajisjeje. Me të enkriptohen databaza lokale, çelësi fiskal dhe kopjet në USB.
///
/// Në Windows çelësin e mbyll vetë sistemi (DPAPI): e hap vetëm llogaria e njëjtë e Windows-it në të njëjtin kompjuter.
/// Në sistemet e tjera ruhet në një skedar që e lexon vetëm pronari i tij.
class Vault {
  Vault._(this.id, this.key, this.encrypted);
  final String id;
  final Uint8List key;

  /// Pronari mund ta fikë enkriptimin e databazës; çelësi fiskal dhe kopjet mbeten gjithmonë të enkriptuara.
  bool encrypted;

  static final _random = Random.secure();
  static Uint8List _bytes(int n) => Uint8List.fromList([for (var i = 0; i < n; i++) _random.nextInt(256)]);

  factory Vault.create() => Vault._(const Uuid().v4(), _bytes(32), true);

  /// Null kur skedari mungon ose Windows-i nuk e hap më çelësin.
  static Vault? load(File f) {
    try {
      final j = jsonDecode(f.readAsStringSync()) as Map, raw = base64Decode(j['key'] as String);
      final key = j['how'] == 'windows' ? _dpapi(raw, protect: false) : raw;
      return key == null || key.length != 32 ? null : Vault._(j['id'] as String, key, j['encrypted'] != false);
    } catch (_) {
      return null;
    }
  }

  void save(File f) {
    final closed = Platform.isWindows ? _dpapi(key, protect: true) : null, tmp = File('${f.path}.ri');
    tmp.writeAsStringSync(jsonEncode({'id': id, 'how': closed == null ? 'file' : 'windows', 'key': base64Encode(closed ?? key), 'encrypted': encrypted}), flush: true);
    if (Platform.isLinux || Platform.isMacOS) Process.runSync('chmod', ['600', tmp.path]);
    tmp.renameSync(f.path);
  }

  String get secret => base64Encode(key);

  /// Fjalëkalimi i databazës; nuk është vetë çelësi, që njëri të mos zbulojë tjetrin.
  static String dbKey(Uint8List key) => '${Hmac(sha256, key).convert(utf8.encode('marketetos-db'))}';

  static GCMBlockCipher _gcm(bool on, Uint8List key, Uint8List nonce) => GCMBlockCipher(AESEngine())..init(on, AEADParameters(KeyParameter(key), 128, nonce, Uint8List(0)));

  /// AES-256-GCM: përveç fshehjes, zbulon edhe çdo ndryshim të skedarit.
  static Uint8List seal(Uint8List key, Uint8List data) {
    final nonce = _bytes(12);
    return Uint8List.fromList([...nonce, ..._gcm(true, key, nonce).process(data)]);
  }

  /// Null kur çelësi është tjetër ose të dhënat janë prishur.
  static Uint8List? open(Uint8List key, Uint8List sealed) {
    if (sealed.length < 28) return null;
    try {
      return _gcm(false, key, Uint8List.sublistView(sealed, 0, 12)).process(Uint8List.sublistView(sealed, 12));
    } catch (_) {
      return null;
    }
  }

  String sealText(String s) => base64Encode(seal(key, utf8.encode(s)));
  String? openText(String s) => switch (open(key, base64Decode(s))) { null => null, final b => utf8.decode(b) };
}

final class _Blob extends Struct {
  @Uint32()
  external int size;
  external Pointer<Uint8> data;
}

typedef _CryptN = Int32 Function(Pointer<_Blob>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Uint32, Pointer<_Blob>);
typedef _CryptD = int Function(Pointer<_Blob>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>, int, Pointer<_Blob>);

Uint8List? _dpapi(Uint8List data, {required bool protect}) => using((a) {
      final f = DynamicLibrary.open('crypt32.dll').lookupFunction<_CryptN, _CryptD>(protect ? 'CryptProtectData' : 'CryptUnprotectData');
      final free = DynamicLibrary.open('kernel32.dll').lookupFunction<Pointer<Void> Function(Pointer<Void>), Pointer<Void> Function(Pointer<Void>)>('LocalFree');
      final i = a<_Blob>(), o = a<_Blob>(), bytes = a<Uint8>(data.length);
      bytes.asTypedList(data.length).setAll(0, data);
      i.ref
        ..size = data.length
        ..data = bytes;
      // 1 = pa asnjë dritare të Windows-it.
      if (f(i, nullptr, nullptr, nullptr, nullptr, 1, o) == 0) return null;
      final out = Uint8List.fromList(o.ref.data.asTypedList(o.ref.size));
      free(o.ref.data.cast());
      return out;
    });

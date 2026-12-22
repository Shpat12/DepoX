import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/api.dart';
import 'package:marketetos/core/local.dart';

/// Lidhja me serverin lokal pas Caddy-t me certifikatë të vetën:
///   TLS_SERVER=127.0.0.1 flutter test test/tls_test.dart
void main() {
  final server = Platform.environment['TLS_SERVER'];
  test('certifikata lokale pranohet vetëm pasi përdoruesi e konfirmon', () async {
    HttpOverrides.global = null;
    final db = await Local.open(':memory:');
    final api = Api(db);
    NeedsTrust? ask;
    try {
      await api.connect(server!);
    } on NeedsTrust catch (e) {
      ask = e;
    }
    expect(ask, isNotNull);
    expect(ask!.fingerprint, hasLength(64));
    expect(db.get('server'), isNull);
    if (Platform.environment['TLS_CODE'] case final code?) expect(ask.fingerprint, code);
    await api.connect(server!, trust: ask.pem);
    expect(api.base, 'https://$server');
    await expectLater(api.call('/auth/login', body: {'username': 'x', 'password': 'y'}), throwsA(isA<ApiError>()));
    // Pas rihapjes certifikata e ruajtur mjafton.
    await expectLater(Api(db).call('/auth/me'), throwsA(isA<ApiError>().having((e) => e.status, 'status', 401)));
  }, skip: server == null ? 'Vendosni TLS_SERVER' : false);
}

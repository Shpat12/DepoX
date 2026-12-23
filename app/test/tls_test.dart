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

  // DOMAIN=market.localhost LAN_ADDRESS=127.0.0.2: emri vjen përmes një porte që mbyllet, si interneti.
  test('adresa lokale mësohet pas kyçjes, pa konfirmim, dhe punon kur bie interneti', () async {
    HttpOverrides.global = null;
    final db = await Local.open(':memory:');
    final wan = await ServerSocket.bind('127.0.0.1', 9443), open = <Socket>[];
    wan.listen((a) async {
      final b = await Socket.connect('127.0.0.1', 443);
      open.addAll([a, b]);
      a.listen(b.add, onDone: b.destroy, onError: (_) => b.destroy());
      b.listen(a.add, onDone: a.destroy, onError: (_) => a.destroy());
    });
    final api = Api(db);
    try {
      await api.connect('market.localhost:9443');
    } on NeedsTrust catch (e) {
      await api.connect('market.localhost:9443', trust: e.pem);
    }
    final r = await api.call('/auth/login', body: {'username': 'pronari', 'password': 'demo1234'}) as Map;
    api.setToken(r['token'] as String);
    await api.learn();
    expect((api.base, api.inside), ('https://127.0.0.2', true));
    await wan.close();
    for (final s in open) {
      s.destroy();
    }
    expect((await api.call('/auth/me') as Map)['username'], 'pronari');
    // Një kompjuter tjetër me të njëjtën IP nuk e ka certifikatën e serverit.
    db.setJson('lan', {'url': 'https://127.0.0.2', 'ca': '${File('/etc/ssl/certs/ca-certificates.crt').readAsStringSync().split('-----END CERTIFICATE-----').first}-----END CERTIFICATE-----\n'});
    await expectLater(Api(db).call('/auth/me'), throwsA(isA<NetworkError>()));
  }, skip: Platform.environment['TLS_TWO'] == null ? 'Vendosni TLS_TWO' : false);
}

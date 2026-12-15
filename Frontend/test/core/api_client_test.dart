import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mc_server_manager/core/config/connection_config.dart';
import 'package:mc_server_manager/core/network/api_client.dart';
import 'package:mc_server_manager/core/network/models.dart';

const config = ConnectionConfig(host: '10.0.0.1', port: 8787, token: 'secret');

ApiClient clientFor(MockClientHandler handler) => ApiClient(
  config,
  client: MockClient(handler),
  timeout: const Duration(milliseconds: 50),
);

Matcher throwsKind(ApiErrorKind kind) =>
    throwsA(isA<ApiException>().having((e) => e.kind, 'kind', kind));

void main() {
  test('testConnection sends the token only after health passes', () async {
    final seen = <String, String?>{};
    final client = clientFor((request) async {
      seen[request.url.path] = request.headers['Authorization'];
      return request.url.path == '/api/health'
          ? http.Response('{"ok":true,"service":"mcm-host-companion"}', 200)
          : http.Response('{"status":"running","pid":42,"uptimeMs":1000}', 200);
    });
    final status = await client.testConnection();
    expect(status.state, ServerState.running);
    expect(status.pid, 42);
    expect(seen, {'/api/health': null, '/api/status': 'Bearer secret'});
  });

  test('maps failures to kinds', () async {
    await expectLater(
      clientFor((_) async => http.Response('{"error":"no"}', 401)).status(),
      throwsKind(ApiErrorKind.unauthorized),
    );
    await expectLater(
      clientFor((_) async => throw http.ClientException('refused')).status(),
      throwsKind(ApiErrorKind.unreachable),
    );
    await expectLater(
      clientFor((_) => Completer<http.Response>().future).status(),
      throwsKind(ApiErrorKind.unreachable),
    );
    await expectLater(
      clientFor((_) async => http.Response('<html>', 200)).status(),
      throwsKind(ApiErrorKind.badResponse),
    );
    await expectLater(
      clientFor((_) async => http.Response('{"service":"router"}', 200))
          .testConnection(),
      throwsKind(ApiErrorKind.badResponse),
    );
  });

  test('surfaces the backend message and code on conflict', () async {
    final client = clientFor(
      (_) async => http.Response(
        '{"error":"Server is already offline.","code":"SERVER_NOT_RUNNING"}',
        409,
      ),
    );
    await expectLater(
      client.stop(),
      throwsA(
        isA<ApiException>()
            .having((e) => e.code, 'code', 'SERVER_NOT_RUNNING')
            .having((e) => e.message, 'message', 'Server is already offline.'),
      ),
    );
  });
}

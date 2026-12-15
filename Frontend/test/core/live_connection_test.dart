import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mc_server_manager/core/config/connection_config.dart';
import 'package:mc_server_manager/core/network/live_connection.dart';
import 'package:mc_server_manager/core/network/models.dart';

const token = 'secret';

/// Minimal stand-in for the companion, over real sockets.
class FakeCompanion {
  FakeCompanion(this._server) {
    _server.listen((request) async {
      if (request.headers.value('authorization') != 'Bearer $token') {
        request.response
          ..statusCode = 401
          ..write('{}');
        await request.response.close();
      } else if (request.uri.path == '/ws') {
        final socket = await WebSocketTransformer.upgrade(request);
        sockets.add(socket);
        socket.listen((_) {});
        socket.add(
          jsonEncode({
            'type': 'snapshot',
            'status': {'status': 'offline', 'ready': false},
            'logs': [
              {'id': sockets.length, 'stream': 'stdout', 'line': 'hello'},
            ],
          }),
        );
      } else {
        request.response.write('{"status":"offline"}');
        await request.response.close();
      }
    });
  }

  static Future<FakeCompanion> bind([int port = 0]) async =>
      FakeCompanion(await HttpServer.bind('127.0.0.1', port));

  final HttpServer _server;
  final sockets = <WebSocket>[];
  late final int port = _server.port;

  ConnectionConfig config([String withToken = token]) =>
      ConnectionConfig(host: '127.0.0.1', port: port, token: withToken);

  Future<void> close() => _server.close(force: true);
}

Future<void> until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('condition not met in time');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late FakeCompanion companion;
  late LiveConnection connection;

  setUp(() async {
    companion = await FakeCompanion.bind();
    connection = LiveConnection(
      firstRetryDelay: const Duration(milliseconds: 20),
      maxRetryDelay: const Duration(milliseconds: 50),
    );
  });
  tearDown(() async {
    connection.dispose();
    await companion.close();
  });

  test(
    'applies snapshot, status and log; ignores malformed messages',
    () async {
      connection.start(companion.config());
      await until(() => connection.link == LinkState.connected);
      expect(connection.status!.state, ServerState.offline);

      companion.sockets.single
        ..add('not json')
        ..add('{"type":"status","status":7}')
        ..add('{"type":"status","status":{"status":"running","pid":7}}')
        ..add('{"type":"log","entry":{"id":2,"stream":"stdout","line":"hi"}}');
      await until(() => connection.logs.length == 2);
      expect(connection.status!.state, ServerState.running);
      expect(connection.logs.map((l) => l.line), ['hello', 'hi']);
      expect(connection.link, LinkState.connected);
    },
  );

  test('reconnects after a drop and replaces logs', () async {
    connection.start(companion.config());
    await until(() => connection.link == LinkState.connected);
    await companion.sockets.first.close();
    await until(
      () =>
          companion.sockets.length == 2 &&
          connection.link == LinkState.connected,
    );
    expect(connection.logs.map((l) => l.id), [2]);
  });

  test('retries while the laptop is offline and recovers', () async {
    final config = companion.config();
    await companion.close();
    connection.start(config);
    await until(() => connection.link == LinkState.retrying);
    expect(connection.error, isNotNull);
    companion = await FakeCompanion.bind(config.port);
    await until(() => connection.link == LinkState.connected);
  });

  test('does not retry a rejected token', () async {
    connection.start(companion.config('wrong'));
    await until(() => connection.link == LinkState.unauthorized);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(connection.link, LinkState.unauthorized);
    expect(companion.sockets, isEmpty);
  });

  test('stays stopped, even when stopped mid-connect', () async {
    connection.start(companion.config());
    connection.stop();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(connection.link, LinkState.idle);

    connection.start(companion.config());
    await until(() => connection.link == LinkState.connected);
    connection.stop();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(connection.link, LinkState.idle);
  });

  test('caps the log buffer', () {
    for (var i = 1; i <= LiveConnection.maxLogs + 10; i++) {
      connection.handleMessage('{"type":"log","entry":{"id":$i,"line":"x"}}');
    }
    expect(connection.logs.length, LiveConnection.maxLogs);
    expect(connection.logs.first.id, 11);
  });
}

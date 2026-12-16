import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mc_server_manager/core/config/connection_config.dart';
import 'package:mc_server_manager/core/network/api_client.dart';
import 'package:mc_server_manager/core/network/models.dart';
import 'package:mc_server_manager/features/server_control/presentation/server_control_card.dart';

void main() {
  late List<String> requests;
  setUp(() => requests = []);

  Future<void> pump(
    WidgetTester tester,
    ServerState state, {
    bool live = true,
    bool canSchedule = false,
    http.Response Function()? respond,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ServerControlCard(
          state: state,
          live: live,
          canSchedule: canSchedule,
          createClient: () => ApiClient(
            const ConnectionConfig(host: 'h', port: 1, token: 't'),
            client: MockClient((request) async {
              requests.add('${request.url.path} ${request.body}'.trim());
              return respond?.call() ??
                  http.Response('{"status":"offline"}', 200);
            }),
          ),
        ),
      ),
    ),
  );

  testWidgets('starts an offline server', (tester) async {
    await pump(tester, ServerState.offline);
    expect(find.text('Stop'), findsNothing);
    await tester.tap(find.text('Start server'));
    await tester.pumpAndSettle();
    expect(requests, ['/api/server/start']);
  });

  testWidgets('stop, restart and force stop need confirmation', (tester) async {
    await pump(tester, ServerState.running);

    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(requests, isEmpty);

    for (final (button, confirm) in [
      ('Stop', 'Stop server'),
      ('Restart', 'Restart server'),
      ('Force stop', 'Kill server'),
    ]) {
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
      await tester.tap(find.text(confirm));
      await tester.pumpAndSettle();
    }
    expect(requests, [
      '/api/server/stop {"force":false}',
      '/api/server/restart',
      '/api/server/stop {"force":true}',
    ]);
  });

  testWidgets('restart can count down and back up first', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(tester, ServerState.running, canSchedule: true);
    await tester.tap(find.text('Restart'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('5 min'));
    await tester.tap(find.text('Back up the world'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start countdown'));
    await tester.pumpAndSettle();
    expect(requests, [
      '/api/server/restart {"delaySeconds":300,"backup":true}',
    ]);
  });

  testWidgets('shows the backend error', (tester) async {
    await pump(
      tester,
      ServerState.offline,
      respond: () => http.Response('{"error":"bat not found"}', 500),
    );
    await tester.tap(find.text('Start server'));
    await tester.pumpAndSettle();
    expect(find.text('bat not found'), findsOneWidget);
  });

  testWidgets('is disabled while disconnected or stopping', (tester) async {
    await pump(tester, ServerState.offline, live: false);
    await tester.tap(find.text('Start server'));
    await pump(tester, ServerState.stopping);
    await tester.tap(find.text('Stopping…'));
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
  });
}

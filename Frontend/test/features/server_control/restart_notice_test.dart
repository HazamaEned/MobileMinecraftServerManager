import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mc_server_manager/core/config/connection_config.dart';
import 'package:mc_server_manager/core/network/api_client.dart';
import 'package:mc_server_manager/core/network/models.dart';
import 'package:mc_server_manager/features/server_control/presentation/restart_notice.dart';

void main() {
  final requests = <String>[];
  setUp(requests.clear);

  Future<void> pump(WidgetTester tester, Map<String, dynamic> json) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RestartNotice(
              status: ServerStatus.fromJson(json),
              createClient: () => ApiClient(
                const ConnectionConfig(host: 'h', port: 1, token: 't'),
                client: MockClient((request) async {
                  requests.add(request.url.path);
                  return http.Response('{"status":"running"}', 200);
                }),
              ),
            ),
          ),
        ),
      );

  testWidgets('shows and cancels a countdown', (tester) async {
    await pump(tester, {
      'status': 'running',
      'scheduledRestart': {
        'remainingMs': 299900,
        'reason': 'user',
        'backup': true,
      },
    });
    // Runs on the real clock, so a slow machine may already show less.
    expect(
      find.textContaining(
        RegExp(r'^Restarting in 4:\d\d, with a world backup\.$'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel restart'));
    await tester.pump();
    expect(requests, ['/api/server/restart/cancel']);
  });

  testWidgets('explains when it gave up after crashes', (tester) async {
    await pump(tester, {
      'status': 'offline',
      'lastExit': {'code': 0, 'crashed': true},
      'crashRestarts': {'count': 3, 'max': 3, 'gaveUp': true},
    });
    expect(find.text('The server crashed'), findsOneWidget);
    expect(find.textContaining('left offline'), findsOneWidget);
    expect(find.text('Cancel restart'), findsNothing);
  });

  test('is not needed normally', () {
    bool needed(Map<String, dynamic> json) =>
        RestartNotice.isNeededFor(ServerStatus.fromJson(json));
    expect(needed({'status': 'running'}), isFalse);
    expect(
      needed({
        'status': 'offline',
        'lastExit': {'code': 0, 'requestedStop': true, 'crashed': false},
      }),
      isFalse,
    );
    expect(
      needed({
        'status': 'running',
        'crashRestarts': {'count': 1, 'max': 3},
      }),
      isTrue,
    );
  });
}

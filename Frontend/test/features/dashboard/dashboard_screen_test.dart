import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mc_server_manager/core/network/live_connection.dart';
import 'package:mc_server_manager/features/dashboard/presentation/dashboard_screen.dart';

void main() {
  testWidgets('shows live status, then marks it stale on disconnect', (
    tester,
  ) async {
    final connection = LiveConnection();
    addTearDown(connection.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: DashboardScreen(
          connection: connection,
          createClient: () => throw UnimplementedError(),
          onOpenConsole: () {},
          onOpenPlayers: () {},
          onOpenBackups: () {},
          onOpenSettings: () {},
          onRetry: () {},
        ),
      ),
    );
    expect(find.text('Connecting…'), findsOneWidget);

    connection.handleMessage(
      '{"type":"snapshot",'
      '"status":{"status":"running","pid":42,"uptimeMs":3661000},'
      '"logs":[{"id":1,"stream":"stdout","line":"Done!"}]}',
    );
    await tester.pump();
    expect(find.text('Running'), findsOneWidget);
    expect(find.text('42'), findsOneWidget);
    expect(find.textContaining('1h 1m'), findsOneWidget);
    expect(find.text('Done!'), findsOneWidget);
    expect(find.text('Connecting…'), findsNothing);

    connection.stop();
    await tester.pump();
    expect(find.text('Last known status'), findsOneWidget);
    expect(find.text('Uptime'), findsNothing);
  });

  testWidgets('shows progress only while starting', (tester) async {
    final connection = LiveConnection();
    addTearDown(connection.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: DashboardScreen(
          connection: connection,
          createClient: () => throw UnimplementedError(),
          onOpenConsole: () {},
          onOpenPlayers: () {},
          onOpenBackups: () {},
          onOpenSettings: () {},
          onRetry: () {},
        ),
      ),
    );
    connection.handleMessage(
      '{"type":"snapshot","status":{"status":"starting"},"logs":'
      '[{"id":1,"stream":"stdout","line":"Preparing level \\"world\\""}]}',
    );
    await tester.pump();
    expect(find.text('Loading world'), findsOneWidget);
    expect(find.text('Step 4 of 5'), findsOneWidget);

    connection.handleMessage(
      '{"type":"log","entry":'
      '{"id":2,"stream":"stdout","line":"Preparing spawn area: 42%"}}',
    );
    await tester.pump();
    expect(find.text('Preparing spawn area: 42%'), findsNWidgets(2));

    connection.handleMessage('{"type":"status","status":{"status":"running"}}');
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  test('formatUptime', () {
    expect(formatUptime(const Duration(seconds: 5)), '5s');
    expect(formatUptime(const Duration(minutes: 2, seconds: 5)), '2m 5s');
    expect(formatUptime(const Duration(days: 1, hours: 2)), '1d 2h 0m');
  });
}

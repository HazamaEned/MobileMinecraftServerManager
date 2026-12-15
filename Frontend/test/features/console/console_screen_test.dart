import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mc_server_manager/core/config/connection_config.dart';
import 'package:mc_server_manager/core/network/api_client.dart';
import 'package:mc_server_manager/core/network/live_connection.dart';
import 'package:mc_server_manager/features/console/presentation/console_screen.dart';

void main() {
  late List<String> sent;
  late LiveConnection connection;
  late int statusCode;

  setUp(() {
    sent = [];
    statusCode = 200;
    connection = LiveConnection();
  });
  tearDown(() => connection.dispose());

  Future<void> pump(WidgetTester tester, String state) async {
    connection.handleMessage(
      '{"type":"snapshot","status":{"status":"$state"},'
      '"logs":[{"id":1,"stream":"stdout","line":"first line"}]}',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ConsoleScreen(
          connection: connection,
          createClient: () => ApiClient(
            const ConnectionConfig(host: 'h', port: 1, token: 't'),
            client: MockClient((request) async {
              sent.add(request.body);
              return http.Response('{"error":"nope"}', statusCode);
            }),
          ),
        ),
      ),
    );
  }

  String inputText(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  testWidgets('shows live lines and sends typed commands', (tester) async {
    await pump(tester, 'running');
    connection.handleMessage(
      '{"type":"log","entry":{"id":2,"stream":"stdout","line":"second line"}}',
    );
    await tester.pump();
    expect(find.text('first line'), findsOneWidget);
    expect(find.text('second line'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'op Steve');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();
    expect(sent, ['{"command":"op Steve"}']);
    expect(inputText(tester), isEmpty);
  });

  testWidgets('keeps the text when sending fails', (tester) async {
    statusCode = 409;
    await pump(tester, 'running');
    await tester.enterText(find.byType(TextField), 'list');
    await tester.tap(find.byTooltip('Send command'));
    await tester.pumpAndSettle();
    expect(find.text('nope'), findsOneWidget);
    expect(inputText(tester), 'list');
  });

  testWidgets('quick commands send, or prefill when incomplete', (
    tester,
  ) async {
    await pump(tester, 'running');
    await tester.tap(find.text('list'));
    await tester.pumpAndSettle();
    expect(sent, ['{"command":"list"}']);
    await tester.tap(find.text('say'));
    await tester.pumpAndSettle();
    expect(sent, hasLength(1));
    expect(inputText(tester), 'say ');
  });

  testWidgets('cannot send while the server is offline', (tester) async {
    await pump(tester, 'offline');
    expect(find.text('Start the server to send commands'), findsOneWidget);
    await tester.tap(find.text('list'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
  });
}

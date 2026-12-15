import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mc_server_manager/core/config/connection_config.dart';
import 'package:mc_server_manager/core/network/api_client.dart';
import 'package:mc_server_manager/features/settings/presentation/settings_screen.dart';

void main() {
  late List<ConnectionConfig> saved;
  setUp(() => saved = []);

  Future<void> pump(WidgetTester tester, {int statusCode = 200}) =>
      tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            onSave: (config) async => saved.add(config),
            createClient: (config) => ApiClient(
              config,
              client: MockClient(
                (request) async => request.url.path == '/api/health'
                    ? http.Response('{"service":"mcm-host-companion"}', 200)
                    : http.Response('{"status":"offline"}', statusCode),
              ),
            ),
          ),
        ),
      );

  Future<void> fill(WidgetTester tester) async {
    await tester.enterText(find.byKey(const Key('address')), '10.0.0.5');
    await tester.enterText(find.byKey(const Key('token')), 'secret');
  }

  testWidgets('explains invalid input instead of saving', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.textContaining('Enter the laptop\'s IP'), findsOneWidget);
    expect(saved, isEmpty);
  });

  testWidgets('saves a valid config', (tester) async {
    await pump(tester);
    await fill(tester);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved.single.host, '10.0.0.5');
    expect(saved.single.port, ConnectionConfig.defaultPort);
    expect(saved.single.token, 'secret');
  });

  testWidgets('test connection reports success and bad token', (tester) async {
    await pump(tester);
    await fill(tester);
    await tester.tap(find.text('Test connection'));
    await tester.pumpAndSettle();
    expect(find.text('Connected. Server is offline.'), findsOneWidget);

    await pump(tester, statusCode: 401);
    await tester.tap(find.text('Test connection'));
    await tester.pumpAndSettle();
    expect(find.text('The laptop rejected the auth token'), findsOneWidget);
  });
}

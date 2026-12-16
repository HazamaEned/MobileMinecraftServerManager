import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mc_server_manager/core/config/connection_config.dart';
import 'package:mc_server_manager/core/network/api_client.dart';
import 'package:mc_server_manager/core/network/live_connection.dart';
import 'package:mc_server_manager/features/players/presentation/players_screen.dart';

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

  void snapshot({
    String state = 'running',
    List<String>? online = const ['Steve'],
  }) => connection.handleMessage(
    jsonEncode({
      'type': 'snapshot',
      'status': {'status': state},
      'logs': <Object>[],
      if (online != null) 'players': {'online': online, 'max': 20},
    }),
  );

  void playersChanged(List<String> online) => connection.handleMessage(
    jsonEncode({
      'type': 'players',
      'players': {'online': online, 'max': 20},
    }),
  );

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: PlayersScreen(
          connection: connection,
          createClient: () => ApiClient(
            const ConnectionConfig(host: 'h', port: 1, token: 't'),
            client: MockClient((request) async {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              sent.add(body['command'] as String);
              return http.Response('{"error":"nope"}', statusCode);
            }),
          ),
        ),
      ),
    );
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String name, String action) async {
    await tap(tester, find.byTooltip('Actions for $name'));
    await tap(
      tester,
      find.descendant(
        of: find.byWidgetPredicate((w) => w is PopupMenuItem),
        matching: find.text(action),
      ),
    );
  }

  Finder button(String label) => find.widgetWithText(OutlinedButton, label);

  testWidgets('follows the live player list', (tester) async {
    snapshot();
    await pump(tester);
    expect(find.text('1 of 20 online'), findsOneWidget);
    playersChanged(['Alex', 'Steve']);
    await tester.pump();
    expect(find.text('Alex'), findsOneWidget);
    expect(find.text('2 of 20 online'), findsOneWidget);
    await tap(tester, find.byTooltip('Refresh player list'));
    expect(sent, ['list']);
  });

  testWidgets('menu sends each command, confirming the serious ones', (
    tester,
  ) async {
    snapshot();
    await pump(tester);

    await choose(tester, 'Steve', 'Ban');
    expect(find.text('Ban Steve?'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    expect(sent, isEmpty);

    for (final action in ['Kick', 'Ban', 'Make operator']) {
      await choose(tester, 'Steve', action);
      await tap(tester, find.widgetWithText(FilledButton, action));
    }
    for (final action in [
      'Remove operator',
      'Add to whitelist',
      'Remove from whitelist',
    ]) {
      await choose(tester, 'Steve', action);
    }
    expect(sent, [
      'kick Steve',
      'ban Steve',
      'op Steve',
      'deop Steve',
      'whitelist add Steve',
      'whitelist remove Steve',
    ]);
    expect(
      find.text(
        "Sent: whitelist remove Steve. See the console for the server's "
        'reply.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('an open menu stays with its player as others come and go', (
    tester,
  ) async {
    snapshot(online: ['Alex', 'Steve']);
    await pump(tester);
    await tap(tester, find.byTooltip('Actions for Steve'));
    playersChanged(['Steve', 'Zed']);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove operator').last);
    await tester.pumpAndSettle();
    expect(sent, ['deop Steve']);
  });

  testWidgets('validates and uses a typed name', (tester) async {
    snapshot(online: []);
    await pump(tester);
    await tap(tester, button('Unban'));
    expect(find.text('Enter a player name'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Al ex');
    await tap(tester, button('Unban'));
    expect(find.textContaining('Use up to 32 letters'), findsOneWidget);
    expect(sent, isEmpty);

    await tester.enterText(find.byType(TextField), ' .Alex ');
    await tap(tester, button('Unban'));
    await tap(tester, button('Add to whitelist'));
    await tap(tester, button('Ban'));
    await tap(tester, find.widgetWithText(FilledButton, 'Ban'));
    expect(sent, ['pardon .Alex', 'whitelist add .Alex', 'ban .Alex']);
  });

  testWidgets('shows the backend error in place of success', (tester) async {
    statusCode = 409;
    snapshot();
    await pump(tester);
    await choose(tester, 'Steve', 'Remove operator');
    expect(find.text('nope'), findsOneWidget);
    expect(find.textContaining('Sent:'), findsNothing);
  });

  testWidgets('is disabled unless connected and running', (tester) async {
    snapshot(state: 'starting');
    await pump(tester);
    expect(
      find.text('The server must be running to manage players'),
      findsOneWidget,
    );
    await tap(tester, find.byTooltip('Actions for Steve'));
    expect(find.text('Kick'), findsNothing);

    snapshot();
    connection.stop();
    await tester.pump();
    expect(find.text('Not connected to the laptop'), findsOneWidget);
    expect(find.text('Last known players'), findsOneWidget);
    expect(find.text('Steve'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(button('Ban')).enabled, isFalse);
  });

  testWidgets('does not send if the link drops while confirming', (
    tester,
  ) async {
    snapshot();
    await pump(tester);
    await choose(tester, 'Steve', 'Kick');
    connection.stop();
    await tester.pump();
    await tap(tester, find.widgetWithText(FilledButton, 'Kick'));
    expect(sent, isEmpty);
  });

  testWidgets('explains an outdated backend', (tester) async {
    snapshot(online: null);
    await pump(tester);
    expect(
      find.textContaining('backend on the laptop needs updating'),
      findsOneWidget,
    );
  });

  testWidgets('disables names that are unsafe in a command', (tester) async {
    snapshot(online: ['bad name']);
    await pump(tester);
    expect(find.text('This name cannot be used in commands'), findsOneWidget);
    await tap(tester, find.byTooltip('Actions for bad name'));
    expect(find.text('Kick'), findsNothing);
  });

  testWidgets('fits a narrow phone with long names and the keyboard open', (
    tester,
  ) async {
    final name = 'W' * 32;
    snapshot(online: [name, 'x' * 200]);
    await pump(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.enterText(find.byType(TextField), name);
    await tap(tester, button('Make operator'));
    await tap(tester, find.widgetWithText(FilledButton, 'Make operator'));
    expect(sent, ['op $name']);
    await choose(tester, name, 'Remove from whitelist');
    expect(sent.last, 'whitelist remove $name');
    expect(tester.takeException(), isNull);
  });
}

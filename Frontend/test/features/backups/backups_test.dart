import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mc_server_manager/core/config/connection_config.dart';
import 'package:mc_server_manager/core/network/api_client.dart';
import 'package:mc_server_manager/core/network/live_connection.dart';
import 'package:mc_server_manager/core/network/models.dart';
import 'package:mc_server_manager/core/theme/app_theme.dart';
import 'package:mc_server_manager/features/backups/presentation/backup_format.dart';
import 'package:mc_server_manager/features/backups/presentation/backups_card.dart';
import 'package:mc_server_manager/features/backups/presentation/backups_screen.dart';

void main() {
  const item = {
    'name': 'world_2026-12-16_10-00-00.zip',
    'createdAt': '2026-12-16T02:00:00.000Z',
    'sizeBytes': 1048576,
  };
  final itemText =
      '${formatBackupDate(DateTime.utc(2026, 12, 16, 2).toLocal())}, 1.0 MB';

  Map<String, Object?> backupsJson({
    bool running = false,
    int? percent,
    String? lastError,
    List<Map<String, Object?>> items = const [item],
  }) => {
    'running': running,
    'percent': percent,
    'lastError': lastError,
    'items': items,
  };

  void usePhone(WidgetTester tester) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 1200);
    addTearDown(tester.view.reset);
  }

  test('formats sizes and dates', () {
    expect(formatBackupSize(0), '0 KB');
    expect(formatBackupSize(10), '1 KB');
    expect(formatBackupSize(512 * 1024), '512 KB');
    expect(formatBackupSize(1024 * 1024 - 1), '1.0 MB');
    expect(formatBackupSize(1536 * 1024), '1.5 MB');
    expect(formatBackupSize(1024 * 1024 * 1024 - 1), '1.0 GB');
    expect(formatBackupDate(DateTime(2026, 1, 2, 3, 4)), '2026-01-02 03:04');
    expect(formatBackupDate(null), 'Unknown date');
  });

  group('BackupsCard', () {
    Future<void> pump(
      WidgetTester tester,
      Map<String, Object?> json, {
      VoidCallback? onOpen,
    }) {
      usePhone(tester);
      return tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: BackupsCard(
              backups: BackupList.fromJson(json),
              onOpen: onOpen ?? () {},
            ),
          ),
        ),
      );
    }

    testWidgets('shows the latest backup and opens the list', (tester) async {
      var opened = 0;
      await pump(tester, backupsJson(), onOpen: () => opened++);
      expect(find.text('Latest: $itemText'), findsOneWidget);
      await tester.tap(find.text('View backups'));
      expect(opened, 1);
    });

    testWidgets('shows none yet with the last error', (tester) async {
      await pump(tester, backupsJson(items: [], lastError: 'x' * 300));
      expect(find.text('No backups yet.'), findsOneWidget);
      final error = tester.widget<Text>(find.textContaining('xxx'));
      expect(error.style?.color, AppColors.red);
    });

    testWidgets('shows progress instead of an old error', (tester) async {
      await pump(tester, backupsJson(running: true, lastError: 'Disk full'));
      expect(find.text('Backing up…'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.textContaining('Disk full'), findsNothing);
    });

    testWidgets('shows how much is done', (tester) async {
      await pump(tester, backupsJson(running: true, percent: 42));
      expect(find.text('Backing up… 42%'), findsOneWidget);
      final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(bar.value, 0.42);
    });
  });

  group('BackupsScreen', () {
    late LiveConnection connection;
    late List<String> requests;
    late Future<http.Response> Function() respond;

    setUp(() {
      connection = LiveConnection();
      requests = [];
      respond = () async => http.Response('{}', 200);
    });
    tearDown(() => connection.dispose());

    Future<void> pump(
      WidgetTester tester, {
      String state = 'running',
      Map<String, Object?>? backups,
    }) {
      usePhone(tester);
      connection.handleMessage(
        jsonEncode({
          'type': 'snapshot',
          'status': {'status': state},
          'logs': <Object>[],
          'backups': backups,
        }),
      );
      return tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: BackupsScreen(
            connection: connection,
            createClient: () => ApiClient(
              const ConnectionConfig(host: 'h', port: 1, token: 't'),
              client: MockClient((request) {
                requests.add('${request.method} ${request.url.path}');
                return respond();
              }),
            ),
          ),
        ),
      );
    }

    bool canBackUp(WidgetTester tester) => tester
        .widget<FilledButton>(
          find.ancestor(
            of: find.text('Back up now'),
            matching: find.bySubtype<FilledButton>(),
          ),
        )
        .enabled;

    testWidgets('requests a backup once and follows its progress', (
      tester,
    ) async {
      final response = Completer<http.Response>();
      respond = () => response.future;
      await pump(tester, backups: backupsJson(items: []));
      expect(find.text('No backups yet.'), findsOneWidget);

      await tester.tap(find.text('Back up now'));
      await tester.pump();
      expect(canBackUp(tester), isFalse);

      connection.handleMessage(
        jsonEncode({
          'type': 'backups',
          'backups': backupsJson(running: true, items: []),
        }),
      );
      response.complete(http.Response('{}', 200));
      await tester.pump();
      await tester.pump();
      // Unknown until the laptop starts archiving.
      double? progress() => tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value;
      expect(progress(), isNull);
      expect(canBackUp(tester), isFalse);

      connection.handleMessage(
        jsonEncode({
          'type': 'backups',
          'backups': backupsJson(running: true, percent: 70, items: []),
        }),
      );
      await tester.pump();
      expect(progress(), 0.7);
      expect(find.text('Backing up… 70%'), findsOneWidget);

      connection.handleMessage(
        jsonEncode({'type': 'backups', 'backups': backupsJson()}),
      );
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text(itemText), findsOneWidget);
      expect(find.text('world_2026-12-16_10-00-00.zip'), findsOneWidget);
      expect(canBackUp(tester), isTrue);
      expect(requests, ['POST /api/backups']);
    });

    testWidgets('shows why a request was rejected', (tester) async {
      respond = () async => http.Response('{"error":"No world folder"}', 409);
      await pump(tester, state: 'offline', backups: backupsJson());
      await tester.tap(find.text('Back up now'));
      await tester.pumpAndSettle();
      final error = tester.widget<Text>(find.text('No world folder'));
      expect(error.style?.color, AppColors.red);
      expect(canBackUp(tester), isTrue);
    });

    testWidgets('survives being closed during a request', (tester) async {
      final response = Completer<http.Response>();
      respond = () => response.future;
      await pump(tester, backups: backupsJson());
      await tester.tap(find.text('Back up now'));
      await tester.pumpWidget(const SizedBox());
      response.complete(http.Response('{}', 200));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    for (final state in ['starting', 'stopping']) {
      testWidgets('is disabled while $state', (tester) async {
        await pump(tester, state: state, backups: backupsJson());
        expect(canBackUp(tester), isFalse);
        expect(
          find.text('Wait for the server to finish $state.'),
          findsOneWidget,
        );
      });
    }

    testWidgets('asks for a backend update when unsupported', (tester) async {
      await pump(tester);
      expect(canBackUp(tester), isFalse);
      expect(find.textContaining('needs updating'), findsOneWidget);
    });

    testWidgets('marks the list as last known when disconnected', (
      tester,
    ) async {
      await pump(tester, backups: backupsJson(running: true));
      connection.stop();
      await tester.pump();
      expect(canBackUp(tester), isFalse);
      expect(find.text('Not connected to the laptop'), findsOneWidget);
      expect(find.text('Last known backups'), findsOneWidget);
      expect(find.text(itemText), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('fits long names and errors on a narrow phone', (tester) async {
      await pump(
        tester,
        backups: backupsJson(
          lastError: 'e' * 300,
          items: [
            {...item, 'name': '${'w' * 200}.zip'},
          ],
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.textContaining('eee'), findsOneWidget);
    });
  });
}

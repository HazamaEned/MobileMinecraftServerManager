import 'package:material_ui/material_ui.dart';

import '../core/config/connection_config.dart';
import '../core/config/connection_store.dart';
import '../core/network/api_client.dart';
import '../core/network/live_connection.dart';
import '../core/theme/app_theme.dart';
import '../features/backups/presentation/backups_screen.dart';
import '../features/console/presentation/console_screen.dart';
import '../features/dashboard/presentation/dashboard_screen.dart';
import '../features/players/presentation/players_screen.dart';
import '../features/settings/presentation/settings_screen.dart';

/// Owns the saved config and the live connection, and ties the connection to
/// the app being visible.
class App extends StatefulWidget {
  const App({super.key, required this.store, this.initialConfig});

  final ConnectionStore store;
  final ConnectionConfig? initialConfig;

  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> {
  final _navigator = GlobalKey<NavigatorState>();
  final _connection = LiveConnection();
  late final AppLifecycleListener _lifecycle;
  late ConnectionConfig? _config = widget.initialConfig;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: _connection.stop,
      onShow: _connect,
    );
    _connect();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _connection.dispose();
    super.dispose();
  }

  void _connect() {
    if (_config case final config?) _connection.start(config);
  }

  Future<void> _save(ConnectionConfig config) async {
    await widget.store.save(config);
    if (!mounted) return;
    setState(() => _config = config);
    _connection.clear();
    _connect();
    // Back to the dashboard; on first run settings is already the home page.
    _navigator.currentState?.popUntil((route) => route.isFirst);
  }

  void _openSettings() {
    _navigator.currentState?.push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(initial: _config, onSave: _save),
      ),
    );
  }

  void _openConsole() {
    _navigator.currentState?.push(
      MaterialPageRoute<void>(
        builder: (_) =>
            ConsoleScreen(connection: _connection, createClient: _createClient),
      ),
    );
  }

  void _openPlayers() {
    _navigator.currentState?.push(
      MaterialPageRoute<void>(
        builder: (_) =>
            PlayersScreen(connection: _connection, createClient: _createClient),
      ),
    );
  }

  void _openBackups() {
    _navigator.currentState?.push(
      MaterialPageRoute<void>(
        builder: (_) =>
            BackupsScreen(connection: _connection, createClient: _createClient),
      ),
    );
  }

  /// Only reachable from screens shown once a config exists.
  ApiClient _createClient() => ApiClient(_config!);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MC Server Manager',
      debugShowCheckedModeBanner: false,
      navigatorKey: _navigator,
      theme: buildAppTheme(),
      home: _config == null
          ? SettingsScreen(onSave: _save)
          : DashboardScreen(
              connection: _connection,
              createClient: _createClient,
              onOpenSettings: _openSettings,
              onOpenConsole: _openConsole,
              onOpenPlayers: _openPlayers,
              onOpenBackups: _openBackups,
              onRetry: _connect,
            ),
    );
  }
}

import 'package:shared_preferences/shared_preferences.dart';

import 'connection_config.dart';

/// Persists the connection settings on the device.
class ConnectionStore {
  final _prefs = SharedPreferencesAsync();

  Future<ConnectionConfig?> load() async {
    final host = await _prefs.getString('host');
    final port = await _prefs.getInt('port');
    final token = await _prefs.getString('token');
    if (host == null || port == null || token == null) return null;
    return ConnectionConfig(host: host, port: port, token: token);
  }

  Future<void> save(ConnectionConfig config) async {
    await _prefs.setString('host', config.host);
    await _prefs.setInt('port', config.port);
    await _prefs.setString('token', config.token);
  }
}

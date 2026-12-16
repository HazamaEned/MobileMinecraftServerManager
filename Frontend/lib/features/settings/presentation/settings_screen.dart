import 'package:material_ui/material_ui.dart';

import '../../../core/config/connection_config.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';

typedef _Result = ({bool ok, String text});

/// Edits and tests the connection to the laptop.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    this.initial,
    required this.onSave,
    this.createClient = ApiClient.new,
  });

  final ConnectionConfig? initial;
  final Future<void> Function(ConnectionConfig config) onSave;
  final ApiClient Function(ConnectionConfig config) createClient;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final _address = TextEditingController(text: widget.initial?.host);
  late final _port = TextEditingController(
    text: '${widget.initial?.port ?? ConnectionConfig.defaultPort}',
  );
  late final _token = TextEditingController(text: widget.initial?.token);

  bool _showToken = false;
  bool _busy = false;
  _Result? _result;

  @override
  void dispose() {
    _address.dispose();
    _port.dispose();
    _token.dispose();
    super.dispose();
  }

  void _clearResult() {
    if (_result != null) setState(() => _result = null);
  }

  /// Parses the form and runs [action], showing its outcome under the form.
  Future<void> _submit(
    Future<_Result?> Function(ConnectionConfig config) action,
  ) async {
    final ConnectionConfig config;
    try {
      config = ConnectionConfig.parse(
        address: _address.text,
        port: _port.text,
        token: _token.text,
      );
    } on FormatException catch (e) {
      setState(() => _result = (ok: false, text: e.message));
      return;
    }

    setState(() {
      _busy = true;
      _result = null;
    });
    _Result? result;
    try {
      result = await action(config);
    } on ApiException catch (e) {
      result = (ok: false, text: e.message);
    } catch (_) {
      result = (ok: false, text: 'Something went wrong. Please try again.');
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = result;
    });
  }

  Future<_Result?> _test(ConnectionConfig config) async {
    final client = widget.createClient(config);
    try {
      final status = await client.testConnection();
      return (ok: true, text: 'Connected. Server is ${status.state.name}.');
    } finally {
      client.close();
    }
  }

  Future<_Result?> _save(ConnectionConfig config) async {
    await widget.onSave(config);
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    return Scaffold(
      appBar: AppBar(title: const Text('Connection')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Run npm start in Backend/ on the laptop. It prints the address '
              'to use here; the token is authToken in Backend/config.json.',
              style: TextStyle(color: AppColors.muted),
            ),
            const SizedBox(height: 20),
            TextField(
              key: const Key('address'),
              controller: _address,
              enabled: !_busy,
              autocorrect: false,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.next,
              onChanged: (_) => _clearResult(),
              decoration: const InputDecoration(
                labelText: 'Laptop IP',
                hintText: '192.168.1.20',
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('port'),
              controller: _port,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.next,
              onChanged: (_) => _clearResult(),
              decoration: const InputDecoration(labelText: 'Port'),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('token'),
              controller: _token,
              enabled: !_busy,
              obscureText: !_showToken,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) => _clearResult(),
              decoration: InputDecoration(
                labelText: 'Auth token',
                suffixIcon: IconButton(
                  tooltip: _showToken ? 'Hide token' : 'Show token',
                  icon: Icon(
                    _showToken ? Icons.visibility_off : Icons.visibility,
                  ),
                  onPressed: () => setState(() => _showToken = !_showToken),
                ),
              ),
            ),
            const SizedBox(height: 16),
            if (result != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Text(
                  result.text,
                  style: TextStyle(
                    color: result.ok ? AppColors.green : AppColors.red,
                  ),
                ),
              ),
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _submit(_test),
              icon: const Icon(Icons.wifi_find),
              label: Text(_busy ? 'Please wait…' : 'Test connection'),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _busy ? null : () => _submit(_save),
              icon: const Icon(Icons.save_outlined),
              label: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}

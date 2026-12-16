import 'package:material_ui/material_ui.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_card.dart';
import 'restart_dialog.dart';

/// Start, stop, restart and force-stop buttons for the server.
class ServerControlCard extends StatefulWidget {
  const ServerControlCard({
    super.key,
    required this.state,
    required this.live,
    this.canSchedule = false,
    required this.createClient,
  });

  final ServerState state;

  /// Whether [state] is current; controls are disabled otherwise.
  final bool live;

  /// Whether the companion supports delayed restarts and backups. An older one
  /// would ignore the options and restart immediately.
  final bool canSchedule;
  final ApiClient Function() createClient;

  @override
  State<ServerControlCard> createState() => _ServerControlCardState();
}

class _ServerControlCardState extends State<ServerControlCard> {
  bool _busy = false;
  String? _error;

  Future<void> _run(Future<void> Function(ApiClient client) action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final client = widget.createClient();
    String? error;
    try {
      await action(client);
    } on ApiException catch (e) {
      error = e.message;
    } finally {
      client.close();
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  Future<void> _confirmThenRun({
    required String title,
    required String message,
    required String confirmLabel,
    required Future<void> Function(ApiClient client) action,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await _run(action);
  }

  void _start() => _run((client) => client.start());

  Future<void> _restart() async {
    final options = await showDialog<RestartOptions>(
      context: context,
      builder: (_) => RestartDialog(canSchedule: widget.canSchedule),
    );
    if (options == null || !mounted) return;
    await _run(
      (client) => client.restart(delay: options.delay, backup: options.backup),
    );
  }

  void _stop() => _confirmThenRun(
    title: 'Stop the server?',
    message: 'The world is saved and players are disconnected.',
    confirmLabel: 'Stop server',
    action: (client) => client.stop(),
  );

  void _forceStop() => _confirmThenRun(
    title: 'Force stop the server?',
    message:
        'This kills the server without saving, so recent progress may be '
        'lost. Only use it if a normal stop does not work.',
    confirmLabel: 'Kill server',
    action: (client) => client.stop(force: true),
  );

  @override
  Widget build(BuildContext context) {
    final enabled = widget.live && !_busy;
    final active =
        widget.state == ServerState.running ||
        widget.state == ServerState.starting;
    return AppCard(
      title: 'Controls',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (active) ...[
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: enabled ? _stop : null,
                    icon: const Icon(Icons.stop),
                    label: const Text('Stop'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: enabled ? _restart : null,
                    icon: const Icon(Icons.restart_alt),
                    label: const Text('Restart'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: AppColors.red),
              onPressed: enabled ? _forceStop : null,
              icon: const Icon(Icons.dangerous_outlined),
              label: const Text('Force stop'),
            ),
          ] else
            FilledButton.icon(
              onPressed: enabled && widget.state == ServerState.offline
                  ? _start
                  : null,
              icon: Icon(
                widget.state == ServerState.stopping
                    ? Icons.hourglass_empty
                    : Icons.play_arrow,
              ),
              label: Text(
                widget.state == ServerState.stopping
                    ? 'Stopping…'
                    : 'Start server',
              ),
            ),
          if (_error case final error?) ...[
            const SizedBox(height: 12),
            Text(error, style: const TextStyle(color: AppColors.red)),
          ],
        ],
      ),
    );
  }
}

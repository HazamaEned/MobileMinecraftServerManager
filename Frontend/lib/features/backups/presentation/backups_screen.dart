import 'package:material_ui/material_ui.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/live_connection.dart';
import '../../../core/network/models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_card.dart';
import 'backup_format.dart';
import 'backup_progress.dart';

/// Starts world backups and lists the ones on the laptop.
class BackupsScreen extends StatefulWidget {
  const BackupsScreen({
    super.key,
    required this.connection,
    required this.createClient,
  });

  final LiveConnection connection;
  final ApiClient Function() createClient;

  @override
  State<BackupsScreen> createState() => _BackupsScreenState();
}

class _BackupsScreenState extends State<BackupsScreen> {
  bool _requesting = false;
  String? _error;

  Future<void> _backUp() async {
    if (_requesting) return;
    setState(() {
      _requesting = true;
      _error = null;
    });
    final client = widget.createClient();
    String? error;
    try {
      await client.startBackup();
    } on ApiException catch (e) {
      error = e.message;
    } finally {
      client.close();
    }
    if (!mounted) return;
    setState(() {
      _requesting = false;
      _error = error;
    });
  }

  /// Why a backup cannot be started now, other than one already running.
  static String? _blockedReason(LiveConnection connection) {
    if (connection.link != LinkState.connected) {
      return 'Not connected to the laptop';
    }
    if (connection.backups == null) {
      return 'The backend on the laptop needs updating to support backups.';
    }
    return switch (connection.status?.state) {
      ServerState.running || ServerState.offline => null,
      ServerState.starting => 'Wait for the server to finish starting.',
      ServerState.stopping => 'Wait for the server to finish stopping.',
      _ => 'The server state is unknown.',
    };
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('World backups')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: widget.connection,
          builder: (context, _) {
            final connection = widget.connection;
            final backups = connection.backups;
            final live = connection.link == LinkState.connected;
            // Whether it is still running is unknown once the link is down.
            final running = live && (backups?.running ?? false);
            final blocked = _blockedReason(connection);
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _BackUpCard(
                  running: running,
                  percent: backups?.percent,
                  notice: running ? null : blocked,
                  requestError: _error,
                  lastError: running ? null : backups?.lastError,
                  onBackUp: blocked == null && !running && !_requesting
                      ? _backUp
                      : null,
                ),
                if (backups != null) ...[
                  const SizedBox(height: 16),
                  _BackupListCard(items: backups.items, live: live),
                ],
                const SizedBox(height: 16),
                const _AboutCard(),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _BackUpCard extends StatelessWidget {
  const _BackUpCard({
    required this.running,
    required this.percent,
    required this.notice,
    required this.requestError,
    required this.lastError,
    required this.onBackUp,
  });

  final bool running;
  final int? percent;
  final String? notice;
  final String? requestError;
  final String? lastError;

  /// Null disables the button.
  final VoidCallback? onBackUp;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      title: 'New backup',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.icon(
            onPressed: onBackUp,
            icon: const Icon(Icons.backup_outlined),
            label: const Text('Back up now'),
          ),
          if (running) ...[
            const SizedBox(height: 12),
            BackupProgress(percent: percent),
          ],
          if (notice case final notice?) ...[
            const SizedBox(height: 12),
            Text(notice, style: const TextStyle(color: AppColors.muted)),
          ],
          if (requestError case final error?) ...[
            const SizedBox(height: 12),
            Text(error, style: const TextStyle(color: AppColors.red)),
          ],
          if (lastError case final error?) ...[
            const SizedBox(height: 12),
            Text(
              'Last backup failed: $error',
              style: const TextStyle(color: AppColors.red),
            ),
          ],
        ],
      ),
    );
  }
}

class _BackupListCard extends StatelessWidget {
  const _BackupListCard({required this.items, required this.live});

  final List<Backup> items;
  final bool live;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      title: live ? 'Backups' : 'Last known backups',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (items.isEmpty)
            const Text(
              'No backups yet.',
              style: TextStyle(color: AppColors.muted),
            ),
          for (final (index, backup) in items.indexed) ...[
            if (index > 0) const Divider(height: 24),
            Text(describeBackup(backup)),
            const SizedBox(height: 2),
            Text(
              backup.name,
              style: const TextStyle(color: AppColors.muted, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}

class _AboutCard extends StatelessWidget {
  const _AboutCard();

  @override
  Widget build(BuildContext context) {
    return const AppCard(
      title: 'About backups',
      child: Text(
        'Backups are zip files stored on the laptop. Once the limit is '
        'reached, the oldest are removed automatically.\n\n'
        'The server cannot be stopped or restarted until a running backup '
        'finishes.\n\n'
        'To restore one, stop the server, then on the laptop replace the '
        'world folder with the one in the zip. The app cannot do this for '
        'you.',
        style: TextStyle(color: AppColors.muted),
      ),
    );
  }
}

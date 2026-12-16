import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/live_connection.dart';
import '../../../core/network/models.dart';
import '../../../core/network/startup_progress.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/log_line.dart';
import '../../../core/widgets/status_badge.dart';
import '../../backups/presentation/backups_card.dart';
import '../../players/presentation/players_card.dart';
import '../../server_control/presentation/restart_notice.dart';
import '../../server_control/presentation/server_control_card.dart';

/// Live overview of the Minecraft server.
class DashboardScreen extends StatelessWidget {
  const DashboardScreen({
    super.key,
    required this.connection,
    required this.createClient,
    required this.onOpenSettings,
    required this.onOpenConsole,
    required this.onOpenPlayers,
    required this.onOpenBackups,
    required this.onRetry,
  });

  final LiveConnection connection;
  final ApiClient Function() createClient;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenConsole;
  final VoidCallback onOpenPlayers;
  final VoidCallback onOpenBackups;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Minecraft Server'),
        actions: [
          IconButton(
            tooltip: 'Connection settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: onOpenSettings,
          ),
        ],
      ),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: connection,
          builder: (context, _) => ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (connection.link != LinkState.connected) ...[
                _LinkCard(
                  connection: connection,
                  onOpenSettings: onOpenSettings,
                  onRetry: onRetry,
                ),
                const SizedBox(height: 16),
              ],
              if (connection.status case final status?) ...[
                if (connection.link == LinkState.connected &&
                    RestartNotice.isNeededFor(status)) ...[
                  RestartNotice(status: status, createClient: createClient),
                  const SizedBox(height: 16),
                ],
                _StatusCard(
                  status: status,
                  startup: connection.startup,
                  live: connection.link == LinkState.connected,
                ),
                const SizedBox(height: 16),
                ServerControlCard(
                  state: status.state,
                  // The companion refuses these while a backup is running.
                  live:
                      connection.link == LinkState.connected &&
                      !(connection.backups?.running ?? false),
                  canSchedule: connection.backups != null,
                  createClient: createClient,
                ),
                const SizedBox(height: 16),
                if (connection.players case final players?) ...[
                  PlayersCard(players: players, onOpen: onOpenPlayers),
                  const SizedBox(height: 16),
                ],
                if (connection.backups case final backups?) ...[
                  BackupsCard(
                    // Progress is a guess once the link is down.
                    backups: connection.link == LinkState.connected
                        ? backups
                        : BackupList(items: backups.items),
                    onOpen: onOpenBackups,
                  ),
                  const SizedBox(height: 16),
                ],
                _RecentLogsCard(
                  logs: connection.logs,
                  onOpenConsole: onOpenConsole,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _LinkCard extends StatelessWidget {
  const _LinkCard({
    required this.connection,
    required this.onOpenSettings,
    required this.onRetry,
  });

  final LiveConnection connection;
  final VoidCallback onOpenSettings;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      title: switch (connection.link) {
        LinkState.unauthorized => 'Not authorized',
        LinkState.retrying => 'Laptop offline',
        _ => 'Connecting…',
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            connection.error ?? 'Looking for the companion on your Wi-Fi.',
            style: const TextStyle(color: AppColors.muted),
          ),
          if (connection.link == LinkState.unauthorized) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: onOpenSettings,
              icon: const Icon(Icons.settings_outlined),
              label: const Text('Open settings'),
            ),
          ] else if (connection.link == LinkState.retrying) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry now'),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.status,
    required this.startup,
    required this.live,
  });

  final ServerStatus status;
  final StartupProgress startup;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status.state) {
      ServerState.running => ('Running', AppColors.green),
      ServerState.starting => ('Starting', AppColors.amber),
      ServerState.stopping => ('Stopping', AppColors.amber),
      ServerState.offline => ('Offline', AppColors.muted),
      ServerState.unknown => ('Unknown', AppColors.muted),
    };
    final exit = status.lastExit;
    return AppCard(
      title: live ? 'Status' : 'Last known status',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StatusBadge(label: label, color: live ? color : AppColors.muted),
          const SizedBox(height: 12),
          if (live && status.state == ServerState.starting) ...[
            _StartupBar(startup),
            const SizedBox(height: 8),
          ],
          // Uptime is a guess once the link is down, so only show it live.
          if (live && status.state != ServerState.offline)
            _Row('Uptime', _Uptime(status: status)),
          if (status.pid case final pid?) _Row('PID', Text('$pid')),
          if (exit != null) _Row('Last exit', Text(_describeExit(exit))),
        ],
      ),
    );
  }

  static String _describeExit(LastExit exit) {
    final how =
        exit.error ??
        (exit.requestedStop
            ? 'Stopped'
            : exit.crashed
            ? 'Crashed (code ${exit.code ?? '?'})'
            : 'Exited on its own (code ${exit.code ?? '?'})');
    final at = exit.at;
    if (at == null) return how;
    String two(int n) => n.toString().padLeft(2, '0');
    return '$how, ${at.year}-${two(at.month)}-${two(at.day)} '
        '${two(at.hour)}:${two(at.minute)}';
  }
}

class _StartupBar extends StatelessWidget {
  const _StartupBar(this.progress);

  final StartupProgress progress;

  @override
  Widget build(BuildContext context) {
    final percent = progress.percent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(percent == null ? progress.label : '${progress.label}: $percent%'),
        const SizedBox(height: 8),
        // Glides between steps instead of jumping.
        TweenAnimationBuilder<double>(
          tween: Tween(end: progress.fraction),
          duration: const Duration(milliseconds: 400),
          builder: (context, value, _) => LinearProgressIndicator(
            value: value,
            minHeight: 8,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Step ${progress.step + 1} of ${progress.stepCount}',
          style: const TextStyle(color: AppColors.muted, fontSize: 12),
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value);

  final String label;
  final Widget value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 88,
            child: Text(label, style: const TextStyle(color: AppColors.muted)),
          ),
          Expanded(child: value),
        ],
      ),
    );
  }
}

/// Ticks once a second on its own so the rest of the screen need not rebuild.
class _Uptime extends StatefulWidget {
  const _Uptime({required this.status});

  final ServerStatus status;

  @override
  State<_Uptime> createState() => _UptimeState();
}

class _UptimeState extends State<_Uptime> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Text(formatUptime(widget.status.uptime));
}

String formatUptime(Duration d) {
  final minutes = d.inMinutes % 60;
  final seconds = d.inSeconds % 60;
  if (d.inDays > 0) return '${d.inDays}d ${d.inHours % 24}h ${minutes}m';
  if (d.inHours > 0) return '${d.inHours}h ${minutes}m ${seconds}s';
  if (minutes > 0) return '${minutes}m ${seconds}s';
  return '${seconds}s';
}

class _RecentLogsCard extends StatelessWidget {
  const _RecentLogsCard({required this.logs, required this.onOpenConsole});

  static const _count = 6;

  final List<LogEntry> logs;
  final VoidCallback onOpenConsole;

  @override
  Widget build(BuildContext context) {
    final recent = logs.skip(logs.length > _count ? logs.length - _count : 0);
    return AppCard(
      title: 'Recent console',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (recent.isEmpty)
            const Text(
              'No output yet.',
              style: TextStyle(color: AppColors.muted),
            ),
          for (final entry in recent) LogLine(entry, maxLines: 2),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: onOpenConsole,
            icon: const Icon(Icons.terminal),
            label: const Text('Open console'),
          ),
        ],
      ),
    );
  }
}

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_card.dart';

/// Reports a crash or a counting-down restart, which can be cancelled here.
class RestartNotice extends StatefulWidget {
  const RestartNotice({
    super.key,
    required this.status,
    required this.createClient,
  });

  final ServerStatus status;
  final ApiClient Function() createClient;

  static bool isNeededFor(ServerStatus status) =>
      status.scheduledRestart != null ||
      (status.crashRestarts?.count ?? 0) > 0 ||
      _isDownAfterCrash(status);

  static bool _isDownAfterCrash(ServerStatus status) =>
      status.state == ServerState.offline &&
      (status.lastExit?.crashed ?? false);

  @override
  State<RestartNotice> createState() => _RestartNoticeState();
}

class _RestartNoticeState extends State<RestartNotice> {
  late final Timer _timer;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (widget.status.scheduledRestart != null) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  Future<void> _cancel() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final client = widget.createClient();
    String? error;
    try {
      await client.cancelRestart();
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

  @override
  Widget build(BuildContext context) {
    final scheduled = widget.status.scheduledRestart;
    final crashes = widget.status.crashRestarts;
    final down = RestartNotice._isDownAfterCrash(widget.status);
    final count = crashes?.count ?? 0;

    final String title;
    final String message;
    if (scheduled != null) {
      title = scheduled.afterCrash ? 'The server crashed' : 'Restart scheduled';
      final left = scheduled.remaining;
      final seconds = (left.inSeconds % 60).toString().padLeft(2, '0');
      final verb = scheduled.afterCrash ? 'Starting again' : 'Restarting';
      message =
          '$verb in ${left.inMinutes}:$seconds'
          '${scheduled.backup ? ', with a world backup' : ''}.';
    } else if (down) {
      title = 'The server crashed';
      message = crashes?.gaveUp ?? false
          ? 'It kept crashing, so it was left offline. Check the console for '
                'the cause before starting it again.'
          : 'It is offline. Check the console for the cause.';
    } else {
      title = 'Restarted after a crash';
      message =
          'The server crashed and was started again automatically '
          '($count of ${crashes?.max ?? count} attempts used).';
    }

    return AppCard(
      title: title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            message,
            style: TextStyle(
              color: scheduled == null && down
                  ? AppColors.red
                  : AppColors.foreground,
            ),
          ),
          if (scheduled != null) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _busy ? null : _cancel,
              icon: const Icon(Icons.close),
              label: const Text('Cancel restart'),
            ),
          ],
          if (_error case final error?) ...[
            const SizedBox(height: 12),
            Text(error, style: const TextStyle(color: AppColors.red)),
          ],
        ],
      ),
    );
  }
}

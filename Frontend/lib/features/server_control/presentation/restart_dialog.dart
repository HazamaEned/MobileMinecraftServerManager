import 'package:material_ui/material_ui.dart';

typedef RestartOptions = ({Duration delay, bool backup});

/// Confirms a restart and asks when to do it. Pops null if cancelled.
class RestartDialog extends StatefulWidget {
  const RestartDialog({super.key, required this.canSchedule});

  final bool canSchedule;

  @override
  State<RestartDialog> createState() => _RestartDialogState();
}

class _RestartDialogState extends State<RestartDialog> {
  Duration _delay = Duration.zero;
  bool _backup = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('Restart the server?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Players will be disconnected until it is back up.'),
          if (widget.canSchedule) ...[
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<Duration>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: Duration.zero, label: Text('Now')),
                  ButtonSegment(
                    value: Duration(minutes: 1),
                    label: Text('1 min'),
                  ),
                  ButtonSegment(
                    value: Duration(minutes: 5),
                    label: Text('5 min'),
                  ),
                ],
                selected: {_delay},
                onSelectionChanged: (selected) =>
                    setState(() => _delay = selected.single),
              ),
            ),
            if (_delay > Duration.zero)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('Players are warned in chat as it counts down.'),
              ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Back up the world'),
              subtitle: const Text('The server stays down until it is done.'),
              value: _backup,
              onChanged: (value) => setState(() => _backup = value ?? false),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, (delay: _delay, backup: _backup)),
          child: Text(
            _delay == Duration.zero ? 'Restart server' : 'Start countdown',
          ),
        ),
      ],
    );
  }
}

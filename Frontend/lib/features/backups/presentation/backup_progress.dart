import 'package:material_ui/material_ui.dart';

/// Progress of the running backup.
class BackupProgress extends StatelessWidget {
  const BackupProgress({super.key, required this.percent});

  /// 0 to 100; null shows an indeterminate bar.
  final int? percent;

  @override
  Widget build(BuildContext context) {
    final percent = this.percent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(percent == null ? 'Backing up…' : 'Backing up… $percent%'),
        const SizedBox(height: 8),
        LinearProgressIndicator(value: percent == null ? null : percent / 100),
      ],
    );
  }
}

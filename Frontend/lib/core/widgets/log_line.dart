import 'package:material_ui/material_ui.dart';

import '../network/models.dart';
import '../theme/app_theme.dart';

/// One console line, coloured by stream.
class LogLine extends StatelessWidget {
  const LogLine(this.entry, {super.key, this.maxLines});

  final LogEntry entry;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    return Text(
      entry.line,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
      style: TextStyle(
        fontFamily: 'monospace',
        fontSize: 12,
        height: 1.5,
        color: switch (entry.stream) {
          'stderr' => AppColors.red,
          'system' => AppColors.muted,
          _ => AppColors.foreground,
        },
      ),
    );
  }
}

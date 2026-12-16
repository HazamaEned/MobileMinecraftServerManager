import '../../../core/network/models.dart';

/// e.g. `512 KB`, `1.5 MB`, `2.0 GB`.
String formatBackupSize(int bytes) {
  // Compared after rounding, so this never shows "1024 KB".
  final kb = (bytes / 1024).ceil();
  if (kb < 1024) return '$kb KB';
  final mb = (bytes / (1024 * 1024)).toStringAsFixed(1);
  if (double.parse(mb) < 1024) return '$mb MB';
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
}

/// Date and size, e.g. `2026-12-16 10:00, 1.5 MB`.
String describeBackup(Backup backup) =>
    '${formatBackupDate(backup.createdAt)}, '
    '${formatBackupSize(backup.sizeBytes)}';

/// `YYYY-MM-DD HH:mm`.
String formatBackupDate(DateTime? at) {
  if (at == null) return 'Unknown date';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${at.year}-${two(at.month)}-${two(at.day)} '
      '${two(at.hour)}:${two(at.minute)}';
}

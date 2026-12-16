import 'package:material_ui/material_ui.dart';

import '../../../core/network/models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_card.dart';
import 'backup_format.dart';

/// Dashboard summary of the world backups.
class BackupsCard extends StatelessWidget {
  const BackupsCard({super.key, required this.backups, required this.onOpen});

  final BackupList backups;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      title: 'World backups',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (backups.running) ...[
            const Text('Backing up…'),
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
          ] else ...[
            if (backups.items.firstOrNull case final latest?)
              Text('Latest: ${describeBackup(latest)}')
            else
              const Text(
                'No backups yet.',
                style: TextStyle(color: AppColors.muted),
              ),
            if (backups.lastError case final error?) ...[
              const SizedBox(height: 8),
              Text(
                'Last backup failed: $error',
                style: const TextStyle(color: AppColors.red),
              ),
            ],
          ],
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: onOpen,
            icon: const Icon(Icons.inventory_2_outlined),
            label: const Text('View backups'),
          ),
        ],
      ),
    );
  }
}

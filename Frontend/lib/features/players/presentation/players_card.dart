import 'package:material_ui/material_ui.dart';

import '../../../core/network/models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_card.dart';
import '../domain/player_action.dart';

/// Dashboard summary of who is online.
class PlayersCard extends StatelessWidget {
  const PlayersCard({super.key, required this.players, required this.onOpen});

  static const _maxNames = 5;

  final PlayerList players;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final names = players.online;
    final hidden = names.length - _maxNames;
    return AppCard(
      title: 'Players',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(playerCountLabel(players)),
          if (names.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              names.take(_maxNames).join(', '),
              style: const TextStyle(color: AppColors.muted),
            ),
            if (hidden > 0)
              Text(
                '+$hidden more',
                style: const TextStyle(color: AppColors.muted),
              ),
          ],
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: onOpen,
            icon: const Icon(Icons.manage_accounts_outlined),
            label: const Text('Manage players'),
          ),
        ],
      ),
    );
  }
}

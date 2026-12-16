import 'package:material_ui/material_ui.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/live_connection.dart';
import '../../../core/network/models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_card.dart';
import '../domain/player_action.dart';

/// Lists who is online, with moderation actions for them and anyone else.
class PlayersScreen extends StatefulWidget {
  const PlayersScreen({
    super.key,
    required this.connection,
    required this.createClient,
  });

  final LiveConnection connection;
  final ApiClient Function() createClient;

  @override
  State<PlayersScreen> createState() => _PlayersScreenState();
}

class _PlayersScreenState extends State<PlayersScreen> {
  static const _otherPlayerActions = [
    PlayerAction.addToWhitelist,
    PlayerAction.removeFromWhitelist,
    PlayerAction.ban,
    PlayerAction.unban,
    PlayerAction.makeOperator,
    PlayerAction.removeOperator,
  ];

  final _name = TextEditingController();
  String? _nameError;
  bool _sending = false;
  String? _error;
  String? _sent;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _canSend =>
      !_sending &&
      widget.connection.link == LinkState.connected &&
      widget.connection.status?.state == ServerState.running;

  Future<void> _send(String command) async {
    if (!_canSend) return;
    setState(() {
      _sending = true;
      _error = null;
      _sent = null;
    });
    final client = widget.createClient();
    String? error;
    try {
      await client.sendCommand(command);
    } on ApiException catch (e) {
      error = e.message;
    } finally {
      client.close();
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _error = error;
      if (error == null) _sent = command;
    });
  }

  Future<void> _perform(PlayerAction action, String name) async {
    final confirmation = _confirmation(action, name);
    if (confirmation != null) {
      final (title, message) = confirmation;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(_label(action)),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    await _send(action.commandFor(name));
  }

  void _performOnTypedName(PlayerAction action) {
    final name = _name.text.trim();
    if (!PlayerAction.isValidName(name)) {
      setState(
        () => _nameError = name.isEmpty
            ? 'Enter a player name'
            : 'Use up to 32 letters, numbers, or the characters _ . *',
      );
      return;
    }
    FocusScope.of(context).unfocus();
    _perform(action, name);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.connection,
      builder: (context, _) {
        final connection = widget.connection;
        final connected = connection.link == LinkState.connected;
        final players = connection.players;
        final canSend = _canSend;
        final notice = !connected
            ? 'Not connected to the laptop'
            : connection.status?.state != ServerState.running
            ? 'The server must be running to manage players'
            : null;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Players'),
            actions: [
              IconButton(
                tooltip: 'Refresh player list',
                icon: const Icon(Icons.refresh),
                // A companion without a player list would ignore the reply.
                onPressed: canSend && players != null
                    ? () => _send('list')
                    : null,
              ),
            ],
          ),
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Outside the scroll view so results are always visible.
                if (notice != null) _Message(notice, color: AppColors.muted),
                if (_error case final error?)
                  _Message(error, color: AppColors.red),
                if (_sent case final sent?)
                  _Message(
                    "Sent: $sent. See the console for the server's reply.",
                    color: AppColors.foreground,
                  ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      spacing: 16,
                      children: [
                        AppCard(
                          title: connected
                              ? 'Online players'
                              : 'Last known players',
                          child: _buildOnline(players, connected, canSend),
                        ),
                        AppCard(
                          title: 'Manage someone else',
                          child: _buildOther(canSend),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildOnline(PlayerList? players, bool connected, bool canSend) {
    if (players == null) {
      return Text(
        connected
            ? 'The backend on the laptop needs updating to show who is online.'
            : 'No player list received yet.',
        style: const TextStyle(color: AppColors.muted),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          playerCountLabel(players),
          style: const TextStyle(color: AppColors.muted),
        ),
        for (final name in players.online.toSet())
          _PlayerRow(
            // Keeps an open menu tied to its player when the list changes.
            key: ValueKey(name),
            name: name,
            enabled: canSend,
            onSelected: (action) => _perform(action, name),
          ),
      ],
    );
  }

  Widget _buildOther(bool canSend) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'For a player who is not online. Whitelist entries only matter '
          'while the whitelist is turned on.',
          style: TextStyle(color: AppColors.muted),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _name,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.done,
          onChanged: (_) {
            if (_nameError != null) setState(() => _nameError = null);
          },
          decoration: InputDecoration(
            labelText: 'Player name',
            errorText: _nameError,
            errorMaxLines: 3,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final action in _otherPlayerActions)
              OutlinedButton.icon(
                onPressed: canSend ? () => _performOnTypedName(action) : null,
                icon: Icon(_icon(action)),
                label: Text(_label(action)),
              ),
          ],
        ),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text, {required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Text(text, style: TextStyle(color: color)),
    );
  }
}

class _PlayerRow extends StatelessWidget {
  const _PlayerRow({
    super.key,
    required this.name,
    required this.enabled,
    required this.onSelected,
  });

  static const _actions = [
    PlayerAction.kick,
    PlayerAction.ban,
    PlayerAction.makeOperator,
    PlayerAction.removeOperator,
    PlayerAction.addToWhitelist,
    PlayerAction.removeFromWhitelist,
  ];

  final String name;
  final bool enabled;
  final ValueChanged<PlayerAction> onSelected;

  @override
  Widget build(BuildContext context) {
    final valid = PlayerAction.isValidName(name);
    return Row(
      children: [
        const Icon(Icons.person_outline, color: AppColors.muted),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
              if (!valid)
                const Text(
                  'This name cannot be used in commands',
                  style: TextStyle(color: AppColors.muted, fontSize: 12),
                ),
            ],
          ),
        ),
        PopupMenuButton<PlayerAction>(
          tooltip: 'Actions for $name',
          enabled: enabled && valid,
          onSelected: onSelected,
          itemBuilder: (context) => [
            for (final action in _actions)
              PopupMenuItem(
                value: action,
                child: Row(
                  children: [
                    Icon(_icon(action), color: AppColors.primary),
                    const SizedBox(width: 12),
                    Flexible(child: Text(_label(action))),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

String _label(PlayerAction action) => switch (action) {
  PlayerAction.kick => 'Kick',
  PlayerAction.ban => 'Ban',
  PlayerAction.unban => 'Unban',
  PlayerAction.makeOperator => 'Make operator',
  PlayerAction.removeOperator => 'Remove operator',
  PlayerAction.addToWhitelist => 'Add to whitelist',
  PlayerAction.removeFromWhitelist => 'Remove from whitelist',
};

IconData _icon(PlayerAction action) => switch (action) {
  PlayerAction.kick => Icons.logout,
  PlayerAction.ban => Icons.block,
  PlayerAction.unban => Icons.lock_open,
  PlayerAction.makeOperator => Icons.add_moderator_outlined,
  PlayerAction.removeOperator => Icons.remove_moderator_outlined,
  PlayerAction.addToWhitelist => Icons.playlist_add,
  PlayerAction.removeFromWhitelist => Icons.playlist_remove,
};

/// Dialog title and message, for actions that need confirming.
(String, String)? _confirmation(PlayerAction action, String name) =>
    switch (action) {
      PlayerAction.kick => (
        'Kick $name?',
        '$name is disconnected from the server, but can rejoin straight away.',
      ),
      PlayerAction.ban => (
        'Ban $name?',
        '$name is disconnected if online, and cannot join again until you '
            'unban them.',
      ),
      PlayerAction.makeOperator => (
        'Make $name an operator?',
        "$name gets full control of the game's commands, including banning "
            'players and stopping the server. Only do this for someone you '
            'trust.',
      ),
      _ => null,
    };

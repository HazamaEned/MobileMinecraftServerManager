import 'package:material_ui/material_ui.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/live_connection.dart';
import '../../../core/network/models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/log_line.dart';

/// Live server output with a command box.
class ConsoleScreen extends StatefulWidget {
  const ConsoleScreen({
    super.key,
    required this.connection,
    required this.createClient,
  });

  final LiveConnection connection;
  final ApiClient Function() createClient;

  @override
  State<ConsoleScreen> createState() => _ConsoleScreenState();
}

class _ConsoleScreenState extends State<ConsoleScreen> {
  /// Entries ending in a space are completed by the user before sending.
  static const _quickCommands = [
    ('list', Icons.people_outline),
    ('save-all', Icons.save_outlined),
    ('time set day', Icons.wb_sunny_outlined),
    ('say ', Icons.campaign_outlined),
  ];

  final _input = TextEditingController();
  final _focus = FocusNode();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _send(String text) async {
    final command = text.trim();
    if (command.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _error = null;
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
      // Keep the text on failure, and anything typed since.
      if (error == null && _input.text == text) _input.clear();
    });
  }

  void _useQuickCommand(String command) {
    if (!command.endsWith(' ')) {
      _send(command);
      return;
    }
    _input.value = TextEditingValue(
      text: command,
      selection: TextSelection.collapsed(offset: command.length),
    );
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Console')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: widget.connection,
          builder: (context, _) {
            final connection = widget.connection;
            final state = connection.status?.state;
            final online = connection.link == LinkState.connected;
            final canSend =
                online &&
                (state == ServerState.running || state == ServerState.starting);
            final notice =
                _error ??
                (!online
                    ? 'Not connected to the laptop'
                    : canSend
                    ? null
                    : 'Start the server to send commands');
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _LogList(logs: connection.logs)),
                const Divider(height: 1),
                if (notice != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Text(
                      notice,
                      style: TextStyle(
                        color: _error == null ? AppColors.muted : AppColors.red,
                      ),
                    ),
                  ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Row(
                    spacing: 8,
                    children: [
                      for (final (command, icon) in _quickCommands)
                        ActionChip(
                          avatar: Icon(icon),
                          label: Text(command.trim()),
                          onPressed: canSend && !_sending
                              ? () => _useQuickCommand(command)
                              : null,
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _input,
                          focusNode: _focus,
                          enabled: canSend,
                          autocorrect: false,
                          enableSuggestions: false,
                          textInputAction: TextInputAction.send,
                          // Keeps the keyboard up for the next command.
                          onEditingComplete: () => _send(_input.text),
                          decoration: const InputDecoration(
                            hintText: 'Command, without the /',
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Send command',
                        icon: const Icon(Icons.send),
                        onPressed: canSend && !_sending
                            ? () => _send(_input.text)
                            : null,
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _LogList extends StatelessWidget {
  const _LogList({required this.logs});

  final List<LogEntry> logs;

  @override
  Widget build(BuildContext context) {
    if (logs.isEmpty) {
      return const Center(
        child: Text('No output yet.', style: TextStyle(color: AppColors.muted)),
      );
    }
    return SelectionArea(
      // Reversed so the view stays pinned to the newest line.
      child: ListView.builder(
        reverse: true,
        padding: const EdgeInsets.all(16),
        itemCount: logs.length,
        itemBuilder: (context, index) => LogLine(logs[logs.length - 1 - index]),
      ),
    );
  }
}

import '../../../core/network/models.dart';

/// Something the server can be told to do with a named player.
enum PlayerAction {
  kick('kick'),
  ban('ban'),
  unban('pardon'),
  makeOperator('op'),
  removeOperator('deop'),
  addToWhitelist('whitelist add'),
  removeFromWhitelist('whitelist remove');

  const PlayerAction(this._command);

  final String _command;

  /// Covers Java names and the `.` or `*` prefixes given to Bedrock players.
  static final _validName = RegExp(r'^[A-Za-z0-9_.*]{1,32}$');

  /// Whether [name] can safely be placed in a console command.
  static bool isValidName(String name) => _validName.hasMatch(name);

  String commandFor(String name) {
    if (!isValidName(name)) throw ArgumentError.value(name, 'name');
    return '$_command $name';
  }
}

/// E.g. `3 of 20 online`.
String playerCountLabel(PlayerList players) {
  final count = players.online.length;
  if (count == 0) return 'Nobody online';
  final max = players.max;
  return max == null ? '$count online' : '$count of $max online';
}

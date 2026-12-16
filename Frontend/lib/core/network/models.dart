enum ServerState { offline, starting, running, stopping, unknown }

/// Mirrors `getStatus()` in `Backend/src/serverManager.js`.
class ServerStatus {
  ServerStatus({
    required this.state,
    required this.ready,
    this.pid,
    this.uptimeAtReceipt = Duration.zero,
    this.lastExit,
    this.scheduledRestart,
    this.crashRestarts,
  }) : _sinceReceipt = Stopwatch()..start();

  factory ServerStatus.fromJson(Map<String, dynamic> json) {
    final lastExit = json['lastExit'];
    final scheduled = json['scheduledRestart'];
    final crashes = json['crashRestarts'];
    return ServerStatus(
      state:
          ServerState.values.asNameMap()[json['status']] ?? ServerState.unknown,
      ready: json['ready'] == true,
      pid: json['pid'] as int?,
      uptimeAtReceipt: Duration(
        milliseconds: (json['uptimeMs'] as num?)?.toInt() ?? 0,
      ),
      lastExit: lastExit is Map<String, dynamic>
          ? LastExit.fromJson(lastExit)
          : null,
      scheduledRestart: scheduled is Map<String, dynamic>
          ? ScheduledRestart.fromJson(scheduled)
          : null,
      crashRestarts: crashes is Map<String, dynamic>
          ? CrashRestarts.fromJson(crashes)
          : null,
    );
  }

  final ServerState state;
  final bool ready;
  final int? pid;
  final Duration uptimeAtReceipt;
  final LastExit? lastExit;

  /// A restart that is counting down, if any.
  final ScheduledRestart? scheduledRestart;
  final CrashRestarts? crashRestarts;
  final Stopwatch _sinceReceipt;

  /// Counted from receipt, so phone and laptop clocks need not agree.
  Duration get uptime => state == ServerState.offline
      ? Duration.zero
      : uptimeAtReceipt + _sinceReceipt.elapsed;
}

/// A pending restart, either asked for or following a crash.
class ScheduledRestart {
  ScheduledRestart({
    required this.remainingAtReceipt,
    this.afterCrash = false,
    this.backup = false,
  }) : _sinceReceipt = Stopwatch()..start();

  factory ScheduledRestart.fromJson(Map<String, dynamic> json) =>
      ScheduledRestart(
        remainingAtReceipt: Duration(
          milliseconds: (json['remainingMs'] as num?)?.toInt() ?? 0,
        ),
        afterCrash: json['reason'] == 'crash',
        backup: json['backup'] == true,
      );

  final Duration remainingAtReceipt;
  final bool afterCrash;

  /// Whether the world is backed up while the server is down.
  final bool backup;
  final Stopwatch _sinceReceipt;

  /// Counted from receipt, so phone and laptop clocks need not agree.
  Duration get remaining {
    final left = remainingAtReceipt - _sinceReceipt.elapsed;
    return left.isNegative ? Duration.zero : left;
  }
}

/// How often the companion has recently restarted the server after a crash.
class CrashRestarts {
  const CrashRestarts({this.count = 0, this.max = 0, this.gaveUp = false});

  factory CrashRestarts.fromJson(Map<String, dynamic> json) => CrashRestarts(
    count: (json['count'] as num?)?.toInt() ?? 0,
    max: (json['max'] as num?)?.toInt() ?? 0,
    gaveUp: json['gaveUp'] == true,
  );

  final int count;
  final int max;

  /// Too many crashes in a row, so the server was left offline.
  final bool gaveUp;
}

/// Who is on the server, as read from its console.
class PlayerList {
  const PlayerList({this.online = const [], this.max});

  factory PlayerList.fromJson(Map<String, dynamic> json) => PlayerList(
    online: [
      for (final name in json['online'] as List<dynamic>) name as String,
    ],
    max: (json['max'] as num?)?.toInt(),
  );

  final List<String> online;

  /// Player limit; null until the server has reported it.
  final int? max;
}

class BackupList {
  const BackupList({
    this.running = false,
    this.percent,
    this.lastError,
    this.items = const [],
  });

  factory BackupList.fromJson(Map<String, dynamic> json) => BackupList(
    running: json['running'] == true,
    percent: (json['percent'] as num?)?.toInt(),
    lastError: json['lastError'] as String?,
    items: [
      for (final item in json['items'] as List<dynamic>)
        Backup.fromJson(item as Map<String, dynamic>),
    ],
  );

  final bool running;

  /// How much of the running backup is done, 0 to 100; null while unknown.
  final int? percent;

  /// Why the latest attempt failed; null if it succeeded.
  final String? lastError;

  /// Newest first.
  final List<Backup> items;
}

class Backup {
  const Backup({required this.name, required this.sizeBytes, this.createdAt});

  factory Backup.fromJson(Map<String, dynamic> json) => Backup(
    name: json['name'] as String,
    sizeBytes: (json['sizeBytes'] as num).toInt(),
    createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '')?.toLocal(),
  );

  /// File name on the laptop.
  final String name;
  final int sizeBytes;
  final DateTime? createdAt;
}

class LastExit {
  const LastExit({
    this.code,
    this.at,
    this.requestedStop = false,
    this.crashed = false,
    this.error,
  });

  factory LastExit.fromJson(Map<String, dynamic> json) => LastExit(
    code: json['code'] as int?,
    at: DateTime.tryParse(json['at'] as String? ?? '')?.toLocal(),
    requestedStop: json['requestedStop'] == true,
    crashed: json['crashed'] == true,
    error: json['error'] as String?,
  );

  final int? code;
  final DateTime? at;
  final bool requestedStop;

  /// Exited without anyone asking it to stop, in the app or in game.
  final bool crashed;
  final String? error;
}

class LogEntry {
  const LogEntry({required this.id, required this.stream, required this.line});

  factory LogEntry.fromJson(Map<String, dynamic> json) => LogEntry(
    id: json['id'] as int,
    stream: json['stream'] as String? ?? 'stdout',
    line: json['line'] as String? ?? '',
  );

  final int id;

  /// `stdout`, `stderr`, or `system` for companion messages.
  final String stream;
  final String line;
}

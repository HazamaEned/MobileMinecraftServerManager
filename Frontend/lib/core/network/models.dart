enum ServerState { offline, starting, running, stopping, unknown }

/// Mirrors `getStatus()` in `Backend/src/serverManager.js`.
class ServerStatus {
  ServerStatus({
    required this.state,
    required this.ready,
    this.pid,
    this.uptimeAtReceipt = Duration.zero,
    this.lastExit,
  }) : _sinceReceipt = Stopwatch()..start();

  factory ServerStatus.fromJson(Map<String, dynamic> json) {
    final lastExit = json['lastExit'];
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
    );
  }

  final ServerState state;
  final bool ready;
  final int? pid;
  final Duration uptimeAtReceipt;
  final LastExit? lastExit;
  final Stopwatch _sinceReceipt;

  /// Counted from receipt, so phone and laptop clocks need not agree.
  Duration get uptime => state == ServerState.offline
      ? Duration.zero
      : uptimeAtReceipt + _sinceReceipt.elapsed;
}

class LastExit {
  const LastExit({this.code, this.at, this.requestedStop = false, this.error});

  factory LastExit.fromJson(Map<String, dynamic> json) => LastExit(
    code: json['code'] as int?,
    at: DateTime.tryParse(json['at'] as String? ?? '')?.toLocal(),
    requestedStop: json['requestedStop'] == true,
    error: json['error'] as String?,
  );

  final int? code;
  final DateTime? at;
  final bool requestedStop;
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

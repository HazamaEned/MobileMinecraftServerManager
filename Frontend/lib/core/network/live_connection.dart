import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/io.dart';

import '../config/connection_config.dart';
import 'api_client.dart';
import 'models.dart';

enum LinkState { idle, connecting, connected, retrying, unauthorized }

/// Keeps a WebSocket to the companion open and exposes the latest state.
///
/// Reconnects with backoff until [stop] is called. A rejected token is the one
/// failure it does not retry, since only new settings can fix it.
class LiveConnection extends ChangeNotifier {
  LiveConnection({
    this.firstRetryDelay = const Duration(seconds: 1),
    this.maxRetryDelay = const Duration(seconds: 15),
  });

  static const maxLogs = 500;

  final Duration firstRetryDelay;
  final Duration maxRetryDelay;

  LinkState _link = LinkState.idle;
  String? _error;
  ServerStatus? _status;
  List<LogEntry> _logs = const [];

  LinkState get link => _link;

  /// Why the link is down, when it is.
  String? get error => _error;

  /// Last known status; stale unless [link] is connected.
  ServerStatus? get status => _status;
  List<LogEntry> get logs => _logs;

  /// Identifies the current connection loop; bumping it retires older loops.
  int _generation = 0;
  int _failures = 0;
  IOWebSocketChannel? _channel;
  Timer? _retryTimer;
  bool _disposed = false;

  void start(ConnectionConfig config) {
    stop();
    _failures = 0;
    unawaited(_run(config, _generation));
  }

  void stop() {
    _generation++;
    _retryTimer?.cancel();
    _retryTimer = null;
    unawaited(_channel?.sink.close());
    _channel = null;
    _setLink(LinkState.idle);
  }

  /// Drops cached state, for when the target laptop changes.
  void clear() {
    _status = null;
    _logs = const [];
    _notify();
  }

  Future<void> _run(ConnectionConfig config, int generation) async {
    bool current() => generation == _generation;

    _setLink(LinkState.connecting, _error);
    final api = ApiClient(config);
    String failure;
    try {
      // A failed upgrade does not say why, so ask over HTTP first.
      await api.status();
      if (!current()) return;

      final channel = IOWebSocketChannel.connect(
        config.webSocket,
        headers: config.authHeaders,
        // Also detects a silently dead link, e.g. after leaving Wi-Fi.
        pingInterval: const Duration(seconds: 10),
        connectTimeout: const Duration(seconds: 5),
      );
      _channel = channel;
      await channel.ready;
      await for (final message in channel.stream) {
        if (!current()) return;
        handleMessage(message);
      }
      failure = 'Lost connection to the laptop';
    } on ApiException catch (e) {
      if (current() && e.kind == ApiErrorKind.unauthorized) {
        _setLink(LinkState.unauthorized, e.message);
        return;
      }
      failure = e.message;
    } catch (_) {
      failure = 'Lost connection to the laptop';
    } finally {
      api.close();
    }

    if (!current()) return;
    _channel = null;
    _setLink(LinkState.retrying, failure);
    final delay = firstRetryDelay * (1 << _failures.clamp(0, 10));
    _failures++;
    _retryTimer = Timer(
      delay < maxRetryDelay ? delay : maxRetryDelay,
      () => unawaited(_run(config, generation)),
    );
  }

  @visibleForTesting
  void handleMessage(Object? raw) {
    try {
      final json = jsonDecode(raw as String) as Map<String, dynamic>;
      switch (json['type']) {
        case 'snapshot':
          final status = ServerStatus.fromJson(
            json['status'] as Map<String, dynamic>,
          );
          // Replace, not merge: log ids restart when the companion does.
          final logs = [
            for (final entry in json['logs'] as List<dynamic>)
              LogEntry.fromJson(entry as Map<String, dynamic>),
          ];
          _status = status;
          _logs = logs;
          _failures = 0;
          _setLink(LinkState.connected);
        case 'status':
          _status = ServerStatus.fromJson(
            json['status'] as Map<String, dynamic>,
          );
          _notify();
        case 'log':
          final entry = LogEntry.fromJson(
            json['entry'] as Map<String, dynamic>,
          );
          final overflow = _logs.length + 1 - maxLogs;
          _logs = [..._logs.skip(overflow > 0 ? overflow : 0), entry];
          _notify();
      }
    } on FormatException {
      // One malformed message is not worth dropping the link over.
    } on TypeError {
      // Same: unexpected shape.
    }
  }

  void _setLink(LinkState link, [String? error]) {
    _link = link;
    _error = error;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }
}

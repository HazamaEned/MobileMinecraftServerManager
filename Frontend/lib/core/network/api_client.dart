import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../config/connection_config.dart';
import 'models.dart';

enum ApiErrorKind { unreachable, unauthorized, rejected, badResponse }

class ApiException implements Exception {
  const ApiException(this.kind, this.message, {this.code});

  final ApiErrorKind kind;

  /// Safe to show to the user.
  final String message;

  /// Backend error code, e.g. `SERVER_ALREADY_ACTIVE`.
  final String? code;

  @override
  String toString() => message;
}

/// HTTP client for the host companion. Every failure is an [ApiException].
class ApiClient {
  ApiClient(
    this.config, {
    http.Client? client,
    this.timeout = const Duration(seconds: 5),
  }) : _client = client ?? http.Client();

  /// Stop and restart only answer once the server has exited, which the
  /// backend allows 30s for by default.
  static const lifecycleTimeout = Duration(seconds: 90);

  final ConnectionConfig config;
  final Duration timeout;
  final http.Client _client;

  /// Checks reachability, then that the token is accepted.
  Future<ServerStatus> testConnection() async {
    final health = await _send('GET', '/api/health');
    if (health['service'] != 'mcm-host-companion') {
      throw const ApiException(
        ApiErrorKind.badResponse,
        'Something else is running at that address',
      );
    }
    return status();
  }

  Future<ServerStatus> status() async =>
      _parseStatus(await _send('GET', '/api/status'));

  Future<ServerStatus> start() async => _parseStatus(
    await _send('POST', '/api/server/start', timeout: lifecycleTimeout),
  );

  Future<ServerStatus> stop({bool force = false}) async => _parseStatus(
    await _send(
      'POST',
      '/api/server/stop',
      body: {'force': force},
      timeout: lifecycleTimeout,
    ),
  );

  /// With a delay or a backup this returns once the restart is scheduled, and
  /// progress arrives over the live connection.
  Future<ServerStatus> restart({
    Duration delay = Duration.zero,
    bool backup = false,
  }) async => _parseStatus(
    await _send(
      'POST',
      '/api/server/restart',
      body: delay > Duration.zero || backup
          ? {'delaySeconds': delay.inSeconds, 'backup': backup}
          : null,
      timeout: lifecycleTimeout,
    ),
  );

  /// Cancels a counting-down restart, including one following a crash.
  Future<ServerStatus> cancelRestart() async =>
      _parseStatus(await _send('POST', '/api/server/restart/cancel'));

  /// Returns once the backup has started; progress arrives over the live
  /// connection.
  Future<void> startBackup() => _send('POST', '/api/backups');

  Future<void> sendCommand(String command) =>
      _send('POST', '/api/server/command', body: {'command': command});

  void close() => _client.close();

  ServerStatus _parseStatus(Map<String, dynamic> json) {
    try {
      return ServerStatus.fromJson(json);
    } on TypeError {
      throw _unexpectedResponse;
    }
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Duration? timeout,
  }) async {
    final request = http.Request(method, config.http(path));
    // Health is public: don't hand the token to an unverified address.
    if (path != '/api/health') request.headers.addAll(config.authHeaders);
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }

    final http.Response response;
    try {
      response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout ?? this.timeout);
    } on TimeoutException {
      throw const ApiException(
        ApiErrorKind.unreachable,
        'The laptop did not respond in time',
      );
    } on http.ClientException {
      throw _unreachable;
    } on IOException {
      throw _unreachable;
    }

    Object? json;
    try {
      json = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      json = null;
    }

    if (response.statusCode == 401) {
      throw const ApiException(
        ApiErrorKind.unauthorized,
        'The laptop rejected the auth token',
        code: 'UNAUTHORIZED',
      );
    }
    if (json is! Map<String, dynamic>) throw _unexpectedResponse;
    if (response.statusCode != 200) {
      throw ApiException(
        ApiErrorKind.rejected,
        json['error']?.toString() ?? 'Request failed',
        code: json['code']?.toString(),
      );
    }
    return json;
  }

  static const _unreachable = ApiException(
    ApiErrorKind.unreachable,
    'Cannot reach the laptop. Is the companion running on the same Wi-Fi?',
  );
  static const _unexpectedResponse = ApiException(
    ApiErrorKind.badResponse,
    'Unexpected response from that address',
  );
}

/// Where the host companion lives and how to authenticate with it.
class ConnectionConfig {
  const ConnectionConfig({
    required this.host,
    required this.port,
    required this.token,
  });

  static const defaultPort = 8787;
  static final _hostPattern = RegExp(
    r'^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$',
  );

  final String host;
  final int port;
  final String token;

  /// Builds a config from form input.
  ///
  /// The companion prints full URLs, so [address] may be a bare host, a
  /// `host:port` pair or a URL. A port inside it wins over [port].
  /// Throws a [FormatException] with a user-facing message.
  factory ConnectionConfig.parse({
    required String address,
    required String port,
    required String token,
  }) {
    final trimmed = address.trim();
    final uri = Uri.tryParse(
      trimmed.contains('://') ? trimmed : 'http://$trimmed',
    );
    if (uri == null || !_hostPattern.hasMatch(uri.host)) {
      throw const FormatException('Enter the laptop\'s IP, e.g. 192.168.1.20');
    }
    final portNumber = uri.hasPort ? uri.port : int.tryParse(port.trim());
    if (portNumber == null || portNumber < 1 || portNumber > 65535) {
      throw const FormatException('Port must be between 1 and 65535');
    }
    final trimmedToken = token.trim();
    if (trimmedToken.isEmpty) {
      throw const FormatException('Enter the authToken from config.json');
    }
    // Anything else cannot be sent in an HTTP header.
    if (!RegExp(r'^[\x21-\x7E]+$').hasMatch(trimmedToken)) {
      throw const FormatException('Token contains invalid characters');
    }
    return ConnectionConfig(
      host: uri.host,
      port: portNumber,
      token: trimmedToken,
    );
  }

  Uri http(String path) =>
      Uri(scheme: 'http', host: host, port: port, path: path);

  Uri get webSocket => Uri(scheme: 'ws', host: host, port: port, path: '/ws');

  Map<String, String> get authHeaders => {'Authorization': 'Bearer $token'};
}

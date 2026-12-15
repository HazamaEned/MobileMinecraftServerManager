import 'package:flutter_test/flutter_test.dart';
import 'package:mc_server_manager/core/config/connection_config.dart';

ConnectionConfig parse(
  String address, {
  String port = '8787',
  String token = 't',
}) => ConnectionConfig.parse(address: address, port: port, token: token);

void main() {
  test('accepts a bare host', () {
    final config = parse(' 192.168.1.20 ');
    expect(
      config.http('/api/status').toString(),
      'http://192.168.1.20:8787/api/status',
    );
    expect(config.webSocket.toString(), 'ws://192.168.1.20:8787/ws');
  });

  test('accepts the URL the companion prints, and its port wins', () {
    final config = parse('http://192.168.1.20:9000/', port: '8787');
    expect(config.host, '192.168.1.20');
    expect(config.port, 9000);
  });

  test('rejects bad input', () {
    expect(() => parse(''), throwsFormatException);
    expect(() => parse('not a host'), throwsFormatException);
    expect(() => parse('10.0.0.1', port: 'abc'), throwsFormatException);
    expect(() => parse('10.0.0.1', port: '70000'), throwsFormatException);
    expect(() => parse('10.0.0.1', token: '  '), throwsFormatException);
    expect(() => parse('10.0.0.1', token: 'a\nb'), throwsFormatException);
  });
}

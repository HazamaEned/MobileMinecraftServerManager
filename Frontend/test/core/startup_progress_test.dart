import 'package:flutter_test/flutter_test.dart';
import 'package:mc_server_manager/core/network/models.dart';
import 'package:mc_server_manager/core/network/startup_progress.dart';

StartupProgress run(
  List<String> lines, {
  StartupProgress from = StartupProgress.initial,
}) => lines.fold(
  from,
  (progress, line) => progress.advance(
    LogEntry(
      id: 1,
      stream: line.startsWith('Starting server:') ? 'system' : 'stdout',
      line: line,
    ),
  ),
);

void main() {
  const info = '[12:00:00] [Server thread/INFO]:';

  test('follows a modded start', () {
    var progress = run(['Starting server: C:/mc/run.bat']);
    expect(progress.label, 'Starting up');
    progress = run(['[main/INFO]: ModLauncher running: args'], from: progress);
    expect(progress.label, 'Loading mods and libraries');
    progress = run([
      '$info Starting minecraft server version 1.20.1',
    ], from: progress);
    expect(progress.label, 'Starting Minecraft');
    progress = run(['$info Preparing level "world"'], from: progress);
    expect(progress.label, 'Loading world');
    progress = run(['$info Preparing spawn area: 50%'], from: progress);
    expect(progress.percent, 50);
    expect(progress.fraction, closeTo(0.9, 1e-9));
  });

  test('never goes backwards within a start', () {
    final progress = run([
      '$info Preparing spawn area: 80%',
      '$info Preparing start region for dimension minecraft:the_nether',
      '$info Preparing spawn area: 0%',
      '$info Preparing level "other"',
      'some unrelated line',
    ]);
    expect(progress.percent, 80);
  });

  test('resets on a new start', () {
    final progress = run([
      '$info Preparing spawn area: 80%',
      'Starting server: C:/mc/run.bat',
    ]);
    expect(progress.step, 0);
    expect(progress.fraction, 0);
  });
}

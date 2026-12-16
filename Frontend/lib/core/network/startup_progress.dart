import 'models.dart';

/// How far a starting server has got, read from its console output.
///
/// Minecraft reports no overall percentage, so this tracks known milestones.
/// Steps a server never prints (e.g. mods on vanilla) are simply skipped.
class StartupProgress {
  const StartupProgress._(this.step, [this.percent]);

  static const initial = StartupProgress._(0);

  static const _labels = [
    'Starting up',
    'Loading mods and libraries',
    'Starting Minecraft',
    'Loading world',
    'Preparing spawn area',
  ];

  static final _milestones = <(int, RegExp)>[
    (
      1,
      RegExp(
        'ModLauncher running|Loading Minecraft .* with Fabric Loader|'
        'Loading libraries, please wait',
      ),
    ),
    (2, RegExp('Starting minecraft server version')),
    (3, RegExp('Preparing level "')),
    (4, RegExp('Preparing start region for|Preparing spawn area')),
  ];
  static final _spawnPercent = RegExp(r'Preparing spawn area: (\d{1,3})%');

  /// Zero-based index of the current step.
  final int step;

  /// Progress within the step, when the server reports it.
  final int? percent;

  int get stepCount => _labels.length;
  String get label => _labels[step];
  double get fraction => (step + (percent ?? 0) / 100) / stepCount;

  /// Returns the progress after [entry]. Never goes backwards within a start.
  StartupProgress advance(LogEntry entry) {
    if (entry.stream == 'system') {
      // Written by the companion each time it launches the .bat.
      return entry.line.startsWith('Starting server:') ? initial : this;
    }
    for (final (milestone, pattern) in _milestones.reversed) {
      if (milestone < step) break;
      if (!pattern.hasMatch(entry.line)) continue;
      final match = _spawnPercent.firstMatch(entry.line);
      final reported = match == null
          ? null
          : int.parse(match.group(1)!).clamp(0, 100);
      // Older versions restart at 0% for each dimension.
      if (milestone == step && (reported ?? 0) <= (percent ?? 0)) return this;
      return StartupProgress._(milestone, reported);
    }
    return this;
  }
}

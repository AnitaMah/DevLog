// Gates line coverage for a handful of directories against coverage/lcov.info
// (produced by `flutter test --coverage`). Run as:
//
//   dart run tool/check_coverage.dart [path/to/lcov.info]
//
// Exits non-zero - failing the CI step that runs it - if any directory
// below [kMinCoverage] falls short of its required percentage.
import 'dart:io';

/// Minimum required line coverage, per top-level directory under lib/.
/// Calibrated a few points under what these measured when this gate was
/// added (step 41: lib/database 86.8%, lib/core 92.9%) - the point is
/// catching a *regression* in the data/core layers, not hitting a specific
/// target; raise these as real coverage grows rather than treating them
/// as a ceiling.
const kMinCoverage = <String, double>{
  'lib/database': 80,
  'lib/core': 85,
};

void main(List<String> args) {
  final lcovPath = args.isNotEmpty ? args[0] : 'coverage/lcov.info';
  final file = File(lcovPath);
  if (!file.existsSync()) {
    stderr.writeln(
        '$lcovPath not found - run `flutter test --coverage` before this script.');
    exit(2);
  }

  final totals = {for (final dir in kMinCoverage.keys) dir: _LineCounts()};

  String? currentDir; // which tracked directory (if any) the current SF: is under
  for (final line in file.readAsLinesSync()) {
    if (line.startsWith('SF:')) {
      final path = line.substring(3).replaceAll('\\', '/');
      currentDir = kMinCoverage.keys
          .cast<String?>()
          .firstWhere((dir) => path.startsWith('$dir/'), orElse: () => null);
    } else if (line.startsWith('DA:') && currentDir != null) {
      final hits = int.parse(line.substring(3).split(',')[1]);
      final counts = totals[currentDir]!;
      counts.total++;
      if (hits > 0) counts.covered++;
    }
  }

  var failed = false;
  for (final entry in kMinCoverage.entries) {
    final counts = totals[entry.key]!;
    final pct = counts.total == 0 ? 0.0 : counts.covered / counts.total * 100;
    final ok = counts.total > 0 && pct >= entry.value;
    if (!ok) failed = true;
    print('${ok ? "OK  " : "FAIL"}  ${entry.key}: ${pct.toStringAsFixed(1)}% '
        '(need >= ${entry.value}%, ${counts.covered}/${counts.total} lines)');
  }

  if (failed) {
    stderr.writeln('Coverage gate failed.');
    exit(1);
  }
}

class _LineCounts {
  int covered = 0;
  int total = 0;
}

// Crash log rotation and content: writes land in the overridden directory,
// rotation kicks in once the active file is large enough, old files beyond
// the kept count are dropped, and nothing beyond the error's type/message
// and a stack trace ever goes in.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:dev_log/helpers/crash_log.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('dev_log_crash_log_test');
    crashLogDir = () async => tempDir;
  });

  tearDown(() async {
    resetCrashLogDir();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('writes an entry with the error type, message and stack trace', () async {
    await logCrash(StateError('boom'), StackTrace.current, library: 'test-lib');

    final file = File('${tempDir.path}/crash.log');
    final contents = await file.readAsString();
    expect(contents, contains('StateError'));
    expect(contents, contains('boom'));
    expect(contents, contains('library: test-lib'));
  });

  test('appends rather than overwriting', () async {
    await logCrash(StateError('first'), StackTrace.current);
    await logCrash(StateError('second'), StackTrace.current);

    final file = File('${tempDir.path}/crash.log');
    final contents = await file.readAsString();
    expect(contents, contains('first'));
    expect(contents, contains('second'));
  });

  test('rotates the active log once it crosses the size threshold', () async {
    final file = File('${tempDir.path}/crash.log');
    await file.writeAsString('x' * kCrashLogMaxBytes);

    await logCrash(StateError('triggers rotation'), StackTrace.current);

    final rotated = File('${tempDir.path}/crash.log.1');
    expect(await rotated.exists(), isTrue);
    expect(await rotated.length(), kCrashLogMaxBytes);

    final active = await file.readAsString();
    expect(active, contains('triggers rotation'));
    expect(active.length, lessThan(kCrashLogMaxBytes));
  });

  test('keeps at most kCrashLogsKept rotated files, dropping the oldest', () async {
    final file = File('${tempDir.path}/crash.log');

    for (var i = 0; i < kCrashLogsKept + 2; i++) {
      await file.writeAsString('x' * kCrashLogMaxBytes);
      await logCrash(StateError('rotation $i'), StackTrace.current);
    }

    expect(await File('${tempDir.path}/crash.log.${kCrashLogsKept + 1}').exists(), isFalse);
    expect(await File('${tempDir.path}/crash.log.$kCrashLogsKept').exists(), isTrue);
  });

  test('listCrashLogs returns the active log then rotated files in order', () async {
    final file = File('${tempDir.path}/crash.log');
    await file.writeAsString('x' * kCrashLogMaxBytes);
    await logCrash(StateError('rotate once'), StackTrace.current);

    final logs = await listCrashLogs();
    expect(logs, hasLength(2));
    expect(logs[0].path, file.path);
    expect(logs[1].path, '${tempDir.path}/crash.log.1');
  });

  test('a write failure is swallowed rather than thrown', () async {
    crashLogDir = () async => Directory('Z:/does/not/exist/at/all');
    await expectLater(logCrash(StateError('boom'), StackTrace.current), completes);
  });
}

import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// A local, rotating record of crashes and uncaught errors.
///
/// Deliberately holds only the error's type and message plus a stack trace
/// - never a note's title/content, a module name, or anything else a user
/// typed. Flutter and Dart exceptions describe code ("FormatException:
/// missing field 'id'"), not the data that triggered them, so this holds
/// as long as callers don't pass user content into an exception message.

/// How many rotated log files are kept (`crash.log.1` .. `crash.log.N`),
/// on top of the active `crash.log`. Oldest is deleted first.
const int kCrashLogsKept = 5;

/// The active log is rotated once it would cross this size.
const int kCrashLogMaxBytes = 1 * 1024 * 1024;

const String _logDirName = 'crash_logs';
const String _logFileName = 'crash.log';

/// Resolves the directory crash logs are written under. Overridable so
/// tests - and any future "where are my logs" setting - don't have to go
/// through path_provider, which isn't available under plain `flutter test`.
Future<Directory> Function() crashLogDir = _appSupportCrashLogDir;

Future<Directory> _appSupportCrashLogDir() async {
  final support = await getApplicationSupportDirectory();
  return Directory('${support.path}/$_logDirName');
}

/// Restores [crashLogDir] to the real app-support location.
void resetCrashLogDir() => crashLogDir = _appSupportCrashLogDir;

/// Appends one entry for [error]/[stackTrace] to the active log, rotating
/// first if it's grown past [kCrashLogMaxBytes].
///
/// Swallows its own failures - a crash log that can't be written is not a
/// reason to crash again on the way out.
Future<void> logCrash(Object error, StackTrace stackTrace, {String? library}) async {
  try {
    final dir = await crashLogDir();
    await dir.create(recursive: true);
    final file = File('${dir.path}/$_logFileName');

    if (await file.exists() && await file.length() >= kCrashLogMaxBytes) {
      await _rotate(dir, file);
    }

    final entry = StringBuffer()
      ..writeln('--- ${DateTime.now().toIso8601String()} ---')
      ..writeln(library != null ? 'library: $library' : 'library: (none)')
      ..writeln('error: ${error.runtimeType}: $error')
      ..writeln(stackTrace.toString())
      ..writeln();
    await file.writeAsString(entry.toString(), mode: FileMode.append, flush: true);
  } catch (_) {
    return;
  }
}

Future<void> _rotate(Directory dir, File active) async {
  final oldest = File('${dir.path}/$_logFileName.$kCrashLogsKept');
  if (await oldest.exists()) await oldest.delete();

  for (var n = kCrashLogsKept - 1; n >= 1; n--) {
    final from = File('${dir.path}/$_logFileName.$n');
    if (await from.exists()) {
      await from.rename('${dir.path}/$_logFileName.${n + 1}');
    }
  }
  await active.rename('${dir.path}/$_logFileName.1');
}

/// Every crash log file currently on disk, active log first, then rotated
/// files oldest-numbered-last. Empty when none exist or the directory is
/// unreadable.
Future<List<File>> listCrashLogs() async {
  final dir = await crashLogDir();
  if (!await dir.exists()) return [];
  try {
    final active = File('${dir.path}/$_logFileName');
    final rotated = <File>[
      for (var n = 1; n <= kCrashLogsKept; n++) File('${dir.path}/$_logFileName.$n'),
    ];
    return [
      if (await active.exists()) active,
      for (final file in rotated)
        if (await file.exists()) file,
    ];
  } on FileSystemException {
    return [];
  }
}

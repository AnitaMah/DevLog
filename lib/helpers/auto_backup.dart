import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Safety copies taken automatically right before something destructive -
/// an import, "Clear all data", or a cascade delete that actually has
/// content under it. Same JSON as the "Backup" action in Settings, so a
/// user who loses data can recover it through the existing "Restore"
/// action without any new machinery.
///
/// Deliberately not surfaced in the UI: these are the net under the
/// trapeze, not a feature. They live in the app's own documents directory,
/// which means they're wiped along with the app - a user's real backups
/// still belong in a file they chose.

/// How many automatic backups are kept. Older ones are deleted oldest-first
/// after each new write, so this can't grow without bound.
const int kAutoBackupsKept = 5;

/// Directory name under the app documents directory.
const String kAutoBackupDirName = 'auto_backups';

/// Resolves the directory the backups go in. Overridable so tests (and any
/// future "where are my backups" setting) don't have to go through
/// path_provider, which isn't available under plain `flutter test`.
Future<Directory> Function() autoBackupDir = _appDocumentsAutoBackupDir;

Future<Directory> _appDocumentsAutoBackupDir() async {
  final docs = await getApplicationDocumentsDirectory();
  return Directory('${docs.path}/$kAutoBackupDirName');
}

/// Restores [autoBackupDir] to the real app-documents location.
void resetAutoBackupDir() => autoBackupDir = _appDocumentsAutoBackupDir;

/// Writes [json] as an automatic backup and returns the file it landed in.
///
/// [reason] goes in the filename (`import`, `clear`, `delete-module`), so a
/// user staring at the directory can tell which operation each copy was
/// taken ahead of.
///
/// Throws if the copy can't be written. Callers are expected to let that
/// propagate and abandon the destructive operation: a delete we can't undo
/// is worse than a delete that didn't happen.
Future<File> writeAutoBackup(String json, {required String reason}) async {
  final dir = await autoBackupDir();
  await dir.create(recursive: true);

  // Colons are illegal in Windows filenames, so the ISO timestamp can't go
  // in as-is.
  final stamp = DateTime.now().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
  var file = File('${dir.path}/devlog-auto-$reason-$stamp.json');
  // Two backups inside the same millisecond would otherwise overwrite each
  // other - and one of them is the copy somebody needs.
  for (var n = 2; file.existsSync(); n++) {
    file = File('${dir.path}/devlog-auto-$reason-$stamp-$n.json');
  }
  await file.writeAsString(json, flush: true);

  await _rotate(dir);
  return file;
}

/// Deletes all but the newest [kAutoBackupsKept] backups. A failure here is
/// swallowed: the copy that matters is already on disk, and refusing the
/// destructive operation because some stale file wouldn't delete would be
/// the wrong trade.
Future<void> _rotate(Directory dir) async {
  try {
    final backups = <File>[
      for (final entry in dir.listSync())
        if (entry is File && _isAutoBackup(entry)) entry,
    ];
    if (backups.length <= kAutoBackupsKept) return;

    // Filenames carry a sortable timestamp, but mtime is the honest answer
    // if a clock moved - and it's what "oldest" means to the user.
    backups.sort((a, b) => a.statSync().modified.compareTo(b.statSync().modified));
    for (final stale in backups.take(backups.length - kAutoBackupsKept)) {
      await stale.delete();
    }
  } on FileSystemException {
    return;
  }
}

bool _isAutoBackup(File file) {
  final name = file.uri.pathSegments.last;
  return name.startsWith('devlog-auto-') && name.endsWith('.json');
}

/// Every automatic backup currently on disk, newest first. Empty when none
/// have been taken or the directory is unreadable.
Future<List<File>> listAutoBackups() async {
  final dir = await autoBackupDir();
  if (!await dir.exists()) return [];
  try {
    final backups = <File>[
      for (final entry in dir.listSync())
        if (entry is File && _isAutoBackup(entry)) entry,
    ];
    backups.sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
    return backups;
  } on FileSystemException {
    return [];
  }
}

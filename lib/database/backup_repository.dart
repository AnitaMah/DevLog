import 'dart:convert';

import '../core/result.dart';
import '../helpers/auto_backup.dart';
import '../helpers/export_schema.dart';
import 'hive_boxes.dart';
import 'module_repository.dart';
import 'note_repository.dart';
import 'preferences_repository.dart';

/// Export/import/backup and the "danger zone" bulk operations, plus
/// cascade-delete-with-backup for modules (the one deletion that's
/// destructive enough to back up first). Depends on [ModuleRepository],
/// [NoteRepository] and [PreferencesRepository] since a backup is a
/// snapshot across all three.
class BackupRepository {
  BackupRepository(this._boxes, this._modules, this._notes, this._preferences);

  final HiveBoxes _boxes;
  final ModuleRepository _modules;
  final NoteRepository _notes;
  final PreferencesRepository _preferences;

  /// Deletes [moduleId] and everything under it, taking an automatic
  /// backup first when the subtree actually holds something, so a
  /// mis-tapped delete of a module full of notes is recoverable through
  /// Settings > Restore; if that backup can't be written, nothing is
  /// deleted. An empty module destroys nothing, so it skips the backup -
  /// the import flows delete a freshly created empty module to roll
  /// themselves back, and that shouldn't spend one of the kept copies.
  Future<Result<void>> deleteModuleWithBackup(String moduleId) async {
    final submodules = _modules.getSubmodules(moduleId);
    final notes = _notes.getNotesForModule(moduleId);
    if (submodules is Err) return Err(submodules.errorOrNull!);
    if (notes is Err) return Err(notes.errorOrNull!);

    final hasContent =
        (submodules as Ok<List>).value.isNotEmpty || (notes as Ok<List>).value.isNotEmpty;
    if (hasContent) {
      await writeAutoBackup(exportBackupAsJson(), reason: 'delete-module');
    }
    return _modules.deleteModule(moduleId);
  }

  /// Strips control characters (anything but tab/newline/carriage return)
  /// from exported note text and tags - leftover paste artifacts or an
  /// attempt to smuggle terminal escape sequences into a file that gets
  /// written and re-displayed verbatim.
  String _sanitizeForExport(String value) =>
      value.replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]'), '');

  /// A JSON-serializable snapshot of every module and note.
  Map<String, dynamic> exportData() {
    return {
      'version': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'modules': _boxes.modules.values
          .map((m) => {
                'id': m.id,
                'title': m.title,
                'parentId': m.parentId,
                'lastOpenedAt': m.lastOpenedAt?.toIso8601String(),
                'iconName': m.iconName,
                'description': m.description,
                'isProject': m.isProject,
                'status': m.status,
                'repoUrl': m.repoUrl,
                'deadline': m.deadline?.toIso8601String(),
                'updatedAt': m.updatedAt?.toIso8601String(),
                'tasks': m.tasks
                    .map((t) => {
                          'title': t.title,
                          'done': t.done,
                          'dueDate': t.dueDate?.toIso8601String(),
                        })
                    .toList(),
              })
          .toList(),
      'notes': _boxes.notes.values
          .map((n) => {
                'id': n.id,
                'moduleId': n.moduleId,
                'title': _sanitizeForExport(n.title),
                'content': _sanitizeForExport(n.content),
                'createdAt': n.createdAt.toIso8601String(),
                'updatedAt': n.updatedAt.toIso8601String(),
                'tags': n.tags.map(_sanitizeForExport).toList(),
                'aiSource': n.aiSource,
              })
          .toList(),
    };
  }

  String exportDataAsJson() => const JsonEncoder.withIndent('  ').convert(exportData());

  /// Replaces every module and note with the contents of a previously
  /// exported JSON string. Returns an [Err] - an [ExportFormatException]
  /// as its cause, naming the offending field - if [jsonStr] isn't a valid
  /// DevLog export, in which case nothing is written.
  Future<Result<void>> importDataFromJson(String jsonStr) => _import(jsonStr, restoreUser: false);

  /// Restores a full device snapshot produced by [exportBackupAsJson]:
  /// every module and note, plus the user's profile and theme preference.
  /// Returns an [Err] if [jsonStr] isn't a valid DevLog backup.
  Future<Result<void>> restoreBackupFromJson(String jsonStr) => _import(jsonStr, restoreUser: true);

  /// The one import path, in four steps that are ordered the way they are
  /// so that no interruption can leave the app with less data than it
  /// started with:
  ///
  /// 1. Validate the whole file ([parseExport]). Every type, reference and
  ///    cap is checked here, with nothing written - so a malformed file
  ///    fails with the old data still in place.
  /// 2. Take an automatic backup of what's about to be replaced, in the
  ///    same format as the Settings "Backup" action, so the user can get
  ///    back to now through "Restore". A backup that can't be written
  ///    aborts the import.
  /// 3. Stage the validated payload in its own box and flush it, with the
  ///    swap marked pending. Still nothing touched in the live boxes.
  /// 4. Swap: clear the live boxes and refill them from the staged
  ///    payload, then drop the staging. If the process dies inside this
  ///    window, the pending mark survives and [finishInterruptedImport]
  ///    replays the swap on next launch.
  Future<Result<void>> _import(String jsonStr, {required bool restoreUser}) async {
    final ValidatedExport validated;
    try {
      validated = parseExport(jsonStr); // step 1 - may throw, writes nothing
    } on FormatException catch (e) {
      return Err(RepositoryError(e.message, cause: e));
    }

    await writeAutoBackup(exportBackupAsJson(), reason: 'import'); // step 2

    final staging = await _boxes.openStagingBox(); // step 3
    await staging.putAll({
      _stagedPayloadKey: jsonStr,
      _stagedRestoreUserKey: restoreUser,
      _stagedPendingKey: true,
    });
    await staging.flush();

    await _applyStagedImport(validated, restoreUser: restoreUser, staging: staging); // step 4
    return const Ok(null);
  }

  static const String _stagedPayloadKey = 'payload';
  static const String _stagedRestoreUserKey = 'restoreUser';
  static const String _stagedPendingKey = 'pending';

  /// Writes a validated payload into the live boxes and clears the staging.
  /// The only part of an import that destroys anything, kept as short as it
  /// can be: all the work that can fail already happened.
  Future<void> _applyStagedImport(
    ValidatedExport export, {
    required bool restoreUser,
    required dynamic staging,
  }) async {
    await _boxes.modules.clear();
    await _boxes.notes.clear();

    for (final module in export.modules) {
      await _boxes.modules.put(module.id, module);
    }
    for (final note in export.notes) {
      await _boxes.notes.put(note.id, note);
    }
    if (restoreUser && export.user != null) {
      _preferences.applyRestoredUser(
        name: export.user!.name,
        email: export.user!.email,
        avatarPath: export.user!.avatarPath,
        isDarkMode: export.user!.isDarkMode,
      );
    }

    await staging.clear();
    await staging.flush();
  }

  /// Replays an import whose swap was interrupted (power loss, kill, crash)
  /// from the payload still staged on disk. A staged payload with no
  /// pending mark is just leftovers and is dropped.
  ///
  /// Called by [HiveBoxes.open]'s caller at startup; exposed for tests,
  /// which don't go through the full startup sequence.
  Future<void> finishInterruptedImport() async {
    final staging = await _boxes.openStagingBox();
    if (staging.isEmpty) return;

    final payload = staging.get(_stagedPayloadKey);
    final pending = staging.get(_stagedPendingKey) == true;
    if (!pending || payload is! String) {
      await staging.clear();
      return;
    }

    try {
      final validated = parseExport(payload);
      await _applyStagedImport(
        validated,
        restoreUser: staging.get(_stagedRestoreUserKey) == true,
        staging: staging,
      );
    } on FormatException {
      // The staged payload was validated before it was written, so this
      // means the staging box itself is damaged. Nothing to replay from -
      // drop it rather than refuse to start, and leave whatever survived
      // in the live boxes alone. The automatic backup from step 2 is the
      // user's way back.
      await staging.clear();
    }
  }

  /// A full snapshot for backup/restore: everything [exportData] covers,
  /// plus the user's profile and theme preference, which "Export data"
  /// deliberately leaves out since that format is meant for sharing/moving
  /// module content rather than restoring a whole device's state.
  Map<String, dynamic> exportBackupData() {
    final data = exportData();
    final user = _preferences.getProfile();
    return {
      ...data,
      'user': user == null
          ? null
          : {
              'name': user.name,
              'email': user.email,
              'avatarPath': user.avatarPath,
              'isDarkMode': user.isDarkMode,
            },
    };
  }

  String exportBackupAsJson() => const JsonEncoder.withIndent('  ').convert(exportBackupData());

  // --- Danger zone ---

  /// Deletes every module and note. Leaves the user's profile and theme
  /// preference untouched. Takes an automatic backup first, so "Delete
  /// everything" stays recoverable through "Restore"; if that backup can't
  /// be written, nothing is deleted.
  Future<Result<void>> clearAllData() async {
    await writeAutoBackup(exportBackupAsJson(), reason: 'clear');
    await _boxes.modules.clear();
    await _boxes.notes.clear();
    await _boxes.noteDrafts.clear();
    return const Ok(null);
  }
}

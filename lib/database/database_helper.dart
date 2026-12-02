import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_flutter/hive_flutter.dart';
import '../helpers/auto_backup.dart';
import '../helpers/export_schema.dart';
import '../helpers/id_generator.dart';
import '../models/account_record.dart';
import '../models/activity_item.dart';
import '../models/module.dart';
import '../models/project_task.dart';
import '../models/user_model.dart';
import '../models/note.dart';
import '../models/note_attachment.dart';
import '../helpers/attachment_storage.dart';
import '../theme/app_theme.dart';

class DatabaseHelper {
  static const String _modulesBox = 'modules';
  static const String _userBox = 'userBox';
  static const String _notesBox = 'notes';
  static const String _noteDraftsBox = 'noteDrafts';
  static const String _accountsBox = 'accounts';

  /// Holds a pending import's payload and the flag saying whether its swap
  /// into the live boxes finished. See [_applyStagedImport].
  static const String _importStagingBox = 'importStaging';

  static const _secureStorage = FlutterSecureStorage();
  static const _encryptionKeyName = 'hive_encryption_key';

  /// The cipher [init] opened the boxes with, kept so boxes opened later
  /// (the import staging box) match. Null under plain `flutter test`, where
  /// the boxes are opened unencrypted by the test's own setup - passing
  /// null to `encryptionCipher` is the same as not passing it.
  static HiveAesCipher? _cipher;

  /// The AES key lives in the platform keystore/keychain, not in the Hive
  /// files themselves - losing it (e.g. clearing secure storage without
  /// clearing app data) makes the boxes unreadable.
  static Future<HiveAesCipher> _loadOrCreateCipher() async {
    final existing = await _secureStorage.read(key: _encryptionKeyName);
    if (existing != null) {
      return HiveAesCipher(base64Url.decode(existing));
    }
    final key = Hive.generateSecureKey();
    await _secureStorage.write(key: _encryptionKeyName, value: base64UrlEncode(key));
    return HiveAesCipher(key);
  }

  /// Opens [name] with [cipher]. A box written before encryption was added
  /// fails the cipher's checksum on open - in that case, read it back in
  /// plaintext once and rewrite it encrypted in place.
  static Future<Box<T>> _openEncryptedBox<T>(String name, HiveAesCipher cipher) async {
    try {
      return await Hive.openBox<T>(name, encryptionCipher: cipher);
    } on HiveError {
      final plain = await Hive.openBox<T>(name);
      final entries = Map<dynamic, T>.from(plain.toMap());
      await plain.close();
      await Hive.deleteBoxFromDisk(name);
      final encrypted = await Hive.openBox<T>(name, encryptionCipher: cipher);
      await encrypted.putAll(entries);
      return encrypted;
    }
  }

  static Future<void> init() async {
    await Hive.initFlutter();
    Hive.registerAdapter(ModuleAdapter());
    Hive.registerAdapter(UserModelAdapter());
    Hive.registerAdapter(NoteAdapter());
    Hive.registerAdapter(NoteAttachmentAdapter());
    Hive.registerAdapter(ProjectTaskAdapter());
    Hive.registerAdapter(AccountRecordAdapter());
    final cipher = await _loadOrCreateCipher();
    _cipher = cipher;
    await _openEncryptedBox<Module>(_modulesBox, cipher);
    await _openEncryptedBox<UserModel>(_userBox, cipher);
    await _openEncryptedBox<Note>(_notesBox, cipher);
    await _openEncryptedBox<dynamic>(_noteDraftsBox, cipher);
    await _openEncryptedBox<AccountRecord>(_accountsBox, cipher);

    // An import that was interrupted between clearing the live boxes and
    // refilling them finishes here, before anything can read half a
    // database. Runs before the theme read below, since a resumed backup
    // restore can carry the user's preference with it.
    await finishInterruptedImport();

    // Restore the saved light/dark preference, if any.
    if (_users.isNotEmpty) {
      AppColors.setDark(_users.getAt(0)!.isDarkMode);
    }
  }

  // --- User / preferences ---
  static Box<UserModel> get _users => Hive.box<UserModel>(_userBox);

  static Future<void> saveThemePreference(bool isDark) async {
    if (_users.isEmpty) {
      await _users.add(UserModel(name: "User", email: "", isDarkMode: isDark));
    } else {
      final user = _users.getAt(0)!;
      user.isDarkMode = isDark;
      await user.save();
    }
  }

  // --- Modules ---
  static Box<Module> get _modules => Hive.box<Module>(_modulesBox);

  static List<Module> getAllModules() => _modules.values.toList();

  static List<Module> getRootModules() =>
      _modules.values.where((m) => m.parentId == null).toList();

  /// Submodules are just [Module]s whose parentId points at [parentId].
  static List<Module> getSubmodules(String parentId) =>
      _modules.values.where((m) => m.parentId == parentId).toList();

  static List<Module> getProjects() =>
      _modules.values.where((m) => m.isProject).toList();

  static Future<void> addModule(Module module) async {
    // Counts module creation as activity too, same as a note's updatedAt
    // being set at construction - without this a freshly created module
    // would be invisible to getRecentActivity until its first edit.
    module.updatedAt ??= DateTime.now();
    await _modules.add(module);
  }

  static Future<void> updateModule(Module module) async {
    module.updatedAt = DateTime.now();
    await module.save();
  }

  /// Looks up a module by id, or null if it doesn't exist (e.g. it was
  /// already deleted by a concurrent action). Deliberately not using
  /// `Iterable.firstWhere` here, since that throws a StateError - and an
  /// uncaught StateError from a double-tapped delete button would crash
  /// the app rather than just being a harmless no-op.
  static Module? _findModule(String moduleId) {
    for (final m in _modules.values) {
      if (m.id == moduleId) return m;
    }
    return null;
  }

  /// Deletes [moduleId] and everything under it - submodules and their
  /// notes included.
  ///
  /// Takes an automatic backup first when the subtree actually holds
  /// something, so a mis-tapped delete of a module full of notes is
  /// recoverable through Settings > Restore; if that backup can't be
  /// written, nothing is deleted. An empty module destroys nothing, so it
  /// skips the backup - the import flows delete a freshly created empty
  /// module to roll themselves back, and that shouldn't spend one of the
  /// kept copies.
  static Future<void> deleteModule(String moduleId) async {
    final module = _findModule(moduleId);
    if (module == null) return; // already deleted - nothing to do

    if (getSubmodules(moduleId).isNotEmpty || getNotesForModule(moduleId).isNotEmpty) {
      await writeAutoBackup(exportBackupAsJson(), reason: 'delete-module');
    }
    await _deleteModuleTree(moduleId);
  }

  /// The recursive half of [deleteModule], split out so the backup is taken
  /// once for the whole subtree rather than once per level.
  static Future<void> _deleteModuleTree(String moduleId) async {
    final module = _findModule(moduleId);
    if (module == null) return;

    for (final child in getSubmodules(moduleId)) {
      await _deleteModuleTree(child.id);
    }
    for (final note in getNotesForModule(moduleId)) {
      await note.delete();
    }
    await module.delete();
  }

  // --- Notes ---
  static Box<Note> get _notes => Hive.box<Note>(_notesBox);

  static List<Note> getAllNotes() => _notes.values.toList();

  static List<Note> getNotesForModule(String moduleId) =>
      _notes.values.where((n) => n.moduleId == moduleId).toList();

  static int getNotesCountForModule(String moduleId) =>
      _notes.values.where((n) => n.moduleId == moduleId).length;

  static Future<Note> addNote(
    String moduleId, {
    String title = 'Untitled note',
    String content = '',
    List<String>? tags,
    String? aiSource,
  }) async {
    final note = Note(
      id: generateId(),
      moduleId: moduleId,
      title: title,
      content: content,
      tags: tags,
      aiSource: aiSource,
    );
    await _notes.add(note);
    return note;
  }

  static Future<void> updateNote(Note note,
      {String? title, String? content, List<String>? tags, String? aiSource, String? moduleId}) async {
    await note.update(title: title, content: content, tags: tags, aiSource: aiSource, moduleId: moduleId);
  }

  static Future<void> addAttachment(Note note, NoteAttachment attachment) async {
    note.attachments.add(attachment);
    await note.save();
  }

  /// Removes the attachment record and deletes its stored copy on disk -
  /// the two are kept in sync here so no call site can do one without the
  /// other and leak an orphaned file.
  static Future<void> removeAttachment(Note note, String attachmentId) async {
    NoteAttachment? attachment;
    for (final a in note.attachments) {
      if (a.id == attachmentId) attachment = a;
    }
    if (attachment == null) return;
    note.attachments.removeWhere((a) => a.id == attachmentId);
    await note.save();
    await deleteAttachmentFile(attachment.storedPath);
  }

  static Future<void> deleteNote(String noteId) async {
    await _noteDrafts.delete(noteId);
    for (final note in _notes.values) {
      if (note.id == noteId) {
        await note.delete();
        return;
      }
    }
    // Already deleted (e.g. a concurrent delete) - nothing to do.
  }

  /// All distinct tags across every note, with how many notes use each,
  /// sorted by popularity (most-used first).
  static List<MapEntry<String, int>> getAllTagsWithCounts() {
    final counts = <String, int>{};
    for (final note in _notes.values) {
      for (final tag in note.tags) {
        counts[tag] = (counts[tag] ?? 0) + 1;
      }
    }
    final entries = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries;
  }

  static List<Note> getNotesByTag(String tag) =>
      _notes.values.where((n) => n.tags.contains(tag)).toList();

  // --- Activity ---

  /// The most recently changed notes and modules, newest first, for the
  /// dashboard's activity feed. A note counts as activity from the moment
  /// it's created (its `updatedAt` is always set); a module counts only
  /// once it's actually been created or edited through [addModule] /
  /// [updateModule] - one saved before [Module.updatedAt] existed, and
  /// never touched since, has nothing to report and is left out rather
  /// than sorted in at the epoch.
  ///
  /// [moduleId] restricts to that module's own activity plus notes inside
  /// it; [tag] restricts to notes carrying that tag (modules have no tags,
  /// so a [tag] filter always excludes module activity); [after]/[before]
  /// bound the timestamp range (inclusive on both ends). Deliberately
  /// plain [DateTime]s rather than a Flutter `DateTimeRange`, so this
  /// stays a pure data-layer query with no UI-toolkit dependency.
  static List<ActivityItem> getRecentActivity({
    int limit = 20,
    String? moduleId,
    String? tag,
    DateTime? after,
    DateTime? before,
  }) {
    bool inRange(DateTime t) =>
        (after == null || !t.isBefore(after)) && (before == null || !t.isAfter(before));

    final items = <ActivityItem>[
      for (final note in _notes.values)
        if ((moduleId == null || note.moduleId == moduleId) &&
            (tag == null || note.tags.contains(tag)) &&
            inRange(note.updatedAt))
          ActivityItem(
            type: ActivityType.note,
            id: note.id,
            title: note.title,
            moduleId: note.moduleId,
            timestamp: note.updatedAt,
          ),
      for (final module in _modules.values)
        if (module.updatedAt != null &&
            tag == null &&
            (moduleId == null || module.id == moduleId) &&
            inRange(module.updatedAt!))
          ActivityItem(
            type: ActivityType.module,
            id: module.id,
            title: module.title,
            moduleId: module.id,
            timestamp: module.updatedAt!,
          ),
    ];
    items.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return items.take(limit).toList();
  }

  // --- Note drafts ---
  //
  // A separate, untyped box (plain maps, no HiveObject) holding in-progress
  // edits for existing notes, keyed by note id. Written far more often than
  // the note editor's own 2s autosave, so it catches edits made just before
  // an unclean close (app/window killed outright, skipping the editor's
  // normal save-on-exit flow) that autosave hasn't committed yet. Cleared as
  // soon as a save or autosave makes the real Note match it again.
  static Box get _noteDrafts => Hive.box(_noteDraftsBox);

  static Map<String, dynamic>? getDraft(String noteId) =>
      (_noteDrafts.get(noteId) as Map?)?.cast<String, dynamic>();

  static Future<void> saveDraft(String noteId,
      {required String title, required String content, required List<String> tags}) async {
    await _noteDrafts.put(noteId, {'title': title, 'content': content, 'tags': tags});
  }

  static Future<void> clearDraft(String noteId) async => _noteDrafts.delete(noteId);

  // --- Accounts ---
  //
  // This box stays on the keychain-held key even once the content boxes move
  // to the password-derived one (step 44): the salt and params needed to
  // derive that key are read from here, before any password has been checked.
  //
  // Credentials only, keyed by [AccountRecord.id]. Deliberately left out of
  // [exportData] and [clearAllData]: a backup file must not carry password
  // hashes, and wiping the content must not lock the user out. Storage only -
  // hashing, verification and lockout decisions belong to the auth layer.
  static Box<AccountRecord> get _accounts =>
      Hive.box<AccountRecord>(_accountsBox);

  static bool get hasAnyAccount => _accounts.isNotEmpty;

  static int get accountCount => _accounts.length;

  static AccountRecord? getAccountById(String id) => _accounts.get(id);

  /// Usernames are stored lowercased, so the lookup is case-insensitive.
  static AccountRecord? getAccountByUsername(String username) {
    final needle = username.trim().toLowerCase();
    for (final account in _accounts.values) {
      if (account.username == needle) return account;
    }
    return null;
  }

  static List<AccountRecord> getAllAccounts() => _accounts.values.toList();

  /// Writes [account] under its own id, lowercasing the username first so
  /// that [getAccountByUsername] stays reliable whatever the caller passed.
  static Future<void> saveAccount(AccountRecord account) async {
    account.username = account.username.trim().toLowerCase();
    await _accounts.put(account.id, account);
  }

  static Future<void> deleteAccount(String id) async => _accounts.delete(id);

  // --- Export / Import ---

  /// Strips control characters (anything but tab/newline/carriage return)
  /// from exported note text and tags - leftover paste artifacts or an
  /// attempt to smuggle terminal escape sequences into a file that gets
  /// written and re-displayed verbatim.
  static String _sanitizeForExport(String value) =>
      value.replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]'), '');

  /// A JSON-serializable snapshot of every module and note.
  static Map<String, dynamic> exportData() {
    return {
      'version': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'modules': _modules.values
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
      'notes': _notes.values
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

  static String exportDataAsJson() =>
      const JsonEncoder.withIndent('  ').convert(exportData());

  /// Replaces every module and note with the contents of a previously
  /// exported JSON string. Throws a [FormatException] - an
  /// [ExportFormatException], naming the offending field - if [jsonStr]
  /// isn't a valid DevLog export, in which case nothing is written.
  static Future<void> importDataFromJson(String jsonStr) =>
      _import(jsonStr, restoreUser: false);

  /// Restores a full device snapshot produced by [exportBackupAsJson]:
  /// every module and note, plus the user's profile and theme preference.
  /// Throws a [FormatException] if [jsonStr] isn't a valid DevLog backup.
  static Future<void> restoreBackupFromJson(String jsonStr) =>
      _import(jsonStr, restoreUser: true);

  /// The one import path, in four steps that are ordered the way they are
  /// so that no interruption can leave the app with less data than it
  /// started with:
  ///
  /// 1. Validate the whole file ([parseExport]). Every type, reference and
  ///    cap is checked here, with nothing written - so a malformed file
  ///    fails with the old data still in place. This is what the previous
  ///    version got wrong: it cleared both boxes and *then* started
  ///    casting, so one bad record anywhere emptied the database.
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
  static Future<void> _import(String jsonStr, {required bool restoreUser}) async {
    final validated = parseExport(jsonStr); // step 1 - may throw, writes nothing

    await writeAutoBackup(exportBackupAsJson(), reason: 'import'); // step 2

    final staging = await _openStagingBox(); // step 3
    await staging.putAll({
      _stagedPayloadKey: jsonStr,
      _stagedRestoreUserKey: restoreUser,
      _stagedPendingKey: true,
    });
    await staging.flush();

    await _applyStagedImport(validated, restoreUser: restoreUser, staging: staging); // step 4
  }

  static const String _stagedPayloadKey = 'payload';
  static const String _stagedRestoreUserKey = 'restoreUser';
  static const String _stagedPendingKey = 'pending';

  static Future<Box> _openStagingBox() =>
      Hive.isBoxOpen(_importStagingBox)
          ? Future.value(Hive.box(_importStagingBox))
          : Hive.openBox(_importStagingBox, encryptionCipher: _cipher);

  /// Writes a validated payload into the live boxes and clears the staging.
  /// The only part of an import that destroys anything, kept as short as it
  /// can be: all the work that can fail already happened.
  static Future<void> _applyStagedImport(
    ValidatedExport export, {
    required bool restoreUser,
    required Box staging,
  }) async {
    await _modules.clear();
    await _notes.clear();

    for (final module in export.modules) {
      await _modules.add(module);
    }
    for (final note in export.notes) {
      await _notes.add(note);
    }
    if (restoreUser) {
      await _applyRestoredUser(export.user);
    }

    await staging.clear();
    await staging.flush();
  }

  /// Replays an import whose swap was interrupted (power loss, kill, crash)
  /// from the payload still staged on disk. A staged payload with no
  /// pending mark is just leftovers and is dropped.
  ///
  /// Called by [init]; exposed for tests, which don't go through init.
  static Future<void> finishInterruptedImport() async {
    final staging = await _openStagingBox();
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

  /// Applies a backup's user block, or leaves the profile alone when the
  /// backup carried none (a plain export, or a backup from before any
  /// profile existed).
  static Future<void> _applyRestoredUser(ValidatedUser? userJson) async {
    if (userJson == null) return;

    final isDark = userJson.isDarkMode;
    if (_users.isEmpty) {
      await _users.add(UserModel(
        name: userJson.name ?? 'User',
        email: userJson.email ?? '',
        avatarPath: userJson.avatarPath ?? 'assets/images/default_avatar.png',
        isDarkMode: isDark,
      ));
    } else {
      final user = _users.getAt(0)!;
      user.name = userJson.name ?? user.name;
      user.email = userJson.email ?? user.email;
      user.avatarPath = userJson.avatarPath ?? user.avatarPath;
      user.isDarkMode = isDark;
      await user.save();
    }
    AppColors.setDark(isDark);
  }

  /// A full snapshot for backup/restore: everything [exportData] covers,
  /// plus the user's profile and theme preference, which "Export data"
  /// deliberately leaves out since that format is meant for sharing/moving
  /// module content rather than restoring a whole device's state.
  static Map<String, dynamic> exportBackupData() {
    final data = exportData();
    final user = _users.isNotEmpty ? _users.getAt(0) : null;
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

  static String exportBackupAsJson() =>
      const JsonEncoder.withIndent('  ').convert(exportBackupData());

  // --- Danger zone ---

  /// Deletes every module and note. Leaves the user's profile and theme
  /// preference untouched. Takes an automatic backup first, so "Delete
  /// everything" stays recoverable through "Restore"; if that backup can't
  /// be written, nothing is deleted.
  static Future<void> clearAllData() async {
    await writeAutoBackup(exportBackupAsJson(), reason: 'clear');
    await _modules.clear();
    await _notes.clear();
    await _noteDrafts.clear();
  }
}

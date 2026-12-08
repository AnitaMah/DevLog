import 'dart:typed_data';

import '../core/result.dart';
import '../models/account_record.dart';
import '../models/activity_item.dart';
import '../models/module.dart';
import '../models/note.dart';
import '../models/note_attachment.dart';
import 'repositories.dart';

/// Thin compatibility facade over [Repositories]. Every method here has the
/// exact signature and throwing behavior the app and its tests already
/// depend on - callers reached through this class never see a [Result],
/// just the value on success or the original exception on failure, same as
/// before the data layer was split into repositories.
///
/// New code (or an existing call site being migrated) should prefer talking
/// to `Repositories.xxx` directly and handling `Result` explicitly -
/// `DatabaseHelper` exists so the ~20 call sites that haven't migrated yet,
/// and every test that pokes this class directly, keep working unchanged.
class DatabaseHelper {
  DatabaseHelper._();

  /// Unwraps [result]: the value on [Ok], or the original exception
  /// ([RepositoryError.cause]) on [Err] - falling back to a plain
  /// [Exception] of the error message on the rare path with no cause.
  static T _unwrap<T>(Result<T> result) => result.when(
        ok: (value) => value,
        err: (error) => throw (error.cause ?? Exception(error.message)),
      );

  static Future<void> init() => Repositories.init();

  static String? get activeOwnerId => Repositories.ownerContext.ownerId;
  static set activeOwnerId(String? value) => Repositories.ownerContext.ownerId = value;

  static bool get contentBoxesOpen => Repositories.boxes.contentBoxesOpen;

  // --- User / preferences ---

  static Future<void> saveThemePreference(bool isDark) async =>
      _unwrap(Repositories.preferences.saveThemePreference(isDark));

  // --- Modules ---

  static List<Module> getAllModules() => _unwrap(Repositories.modules.getAllModules());

  static List<Module> getRootModules() => _unwrap(Repositories.modules.getRootModules());

  static List<Module> getSubmodules(String parentId) =>
      _unwrap(Repositories.modules.getSubmodules(parentId));

  static List<Module> getProjects() => _unwrap(Repositories.modules.getProjects());

  static Future<void> addModule(Module module) async =>
      _unwrap(Repositories.modules.addModule(module));

  static Future<void> updateModule(Module module) async =>
      _unwrap(Repositories.modules.updateModule(module));

  static Future<void> deleteModule(String moduleId) async =>
      _unwrap(await Repositories.backup.deleteModuleWithBackup(moduleId));

  // --- Notes ---

  static List<Note> getAllNotes() => _unwrap(Repositories.notes.getAllNotes());

  static List<Note> getNotesForModule(String moduleId) =>
      _unwrap(Repositories.notes.getNotesForModule(moduleId));

  static int getNotesCountForModule(String moduleId) =>
      _unwrap(Repositories.notes.getNotesCountForModule(moduleId));

  static Future<Note> addNote(
    String moduleId, {
    String title = 'Untitled note',
    String content = '',
    List<String>? tags,
    String? aiSource,
  }) async =>
      _unwrap(Repositories.notes.addNote(moduleId, title: title, content: content, tags: tags, aiSource: aiSource));

  static Future<void> updateNote(Note note,
          {String? title, String? content, List<String>? tags, String? aiSource, String? moduleId}) async =>
      _unwrap(Repositories.notes
          .updateNote(note, title: title, content: content, tags: tags, aiSource: aiSource, moduleId: moduleId));

  static Future<void> addAttachment(Note note, NoteAttachment attachment) async =>
      _unwrap(Repositories.notes.addAttachment(note, attachment));

  static Future<void> removeAttachment(Note note, String attachmentId) async =>
      _unwrap(await Repositories.notes.removeAttachment(note, attachmentId));

  static Future<void> deleteNote(String noteId) async => _unwrap(Repositories.notes.deleteNote(noteId));

  static List<MapEntry<String, int>> getAllTagsWithCounts() =>
      _unwrap(Repositories.notes.getAllTagsWithCounts());

  static List<Note> getNotesByTag(String tag) => _unwrap(Repositories.notes.getNotesByTag(tag));

  // --- Activity ---

  static List<ActivityItem> getRecentActivity({
    int limit = 20,
    String? moduleId,
    String? tag,
    DateTime? after,
    DateTime? before,
  }) =>
      _unwrap(Repositories.activity.getRecentActivity(
        limit: limit,
        moduleId: moduleId,
        tag: tag,
        after: after,
        before: before,
      ));

  // --- Note drafts ---

  static Map<String, dynamic>? getDraft(String noteId) => Repositories.notes.getDraft(noteId);

  static Future<void> saveDraft(String noteId,
          {required String title, required String content, required List<String> tags}) async =>
      _unwrap(Repositories.notes.saveDraft(noteId, title: title, content: content, tags: tags));

  static Future<void> clearDraft(String noteId) async => _unwrap(Repositories.notes.clearDraft(noteId));

  // --- Accounts ---

  static bool get hasAnyAccount => Repositories.accounts.hasAnyAccount;

  static int get accountCount => Repositories.accounts.accountCount;

  static AccountRecord? getAccountById(String id) => Repositories.accounts.getAccountById(id);

  static AccountRecord? getAccountByUsername(String username) =>
      Repositories.accounts.getAccountByUsername(username);

  static List<AccountRecord> getAllAccounts() => Repositories.accounts.getAllAccounts();

  static Future<void> saveAccount(AccountRecord account) async =>
      _unwrap(Repositories.accounts.saveAccount(account));

  static Future<void> deleteAccount(String id) async => _unwrap(Repositories.accounts.deleteAccount(id));

  // --- Ownership admin (steps 42-44) ---

  static Future<void> claimOrphanedContent(String ownerId) async =>
      _unwrap(Repositories.accounts.claimOrphanedContent(ownerId));

  static Future<void> deleteContentForOwner(String ownerId) async =>
      _unwrap(Repositories.accounts.deleteContentForOwner(ownerId));

  static Future<void> migrateContentEncryptionKey(Uint8List newKey) async => _unwrap(
      await Repositories.accounts.migrateContentEncryptionKey(newKey, backup: Repositories.backup));

  // --- Export / Import ---

  static Map<String, dynamic> exportData() => Repositories.backup.exportData();

  static String exportDataAsJson() => Repositories.backup.exportDataAsJson();

  static Future<void> importDataFromJson(String jsonStr) async =>
      _unwrap(await Repositories.backup.importDataFromJson(jsonStr));

  static Future<void> restoreBackupFromJson(String jsonStr) async =>
      _unwrap(await Repositories.backup.restoreBackupFromJson(jsonStr));

  static Future<void> finishInterruptedImport() => Repositories.backup.finishInterruptedImport();

  static Map<String, dynamic> exportBackupData() => Repositories.backup.exportBackupData();

  static String exportBackupAsJson() => Repositories.backup.exportBackupAsJson();

  // --- Danger zone ---

  static Future<void> clearAllData() async => _unwrap(await Repositories.backup.clearAllData());
}

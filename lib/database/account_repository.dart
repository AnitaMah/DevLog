import 'dart:typed_data';

import 'package:hive_flutter/hive_flutter.dart';

import '../core/result.dart';
import '../helpers/auto_backup.dart';
import '../models/account_record.dart';
import '../models/module.dart';
import '../models/note.dart';
import 'backup_repository.dart';
import 'hive_boxes.dart';

/// Account credentials, keyed by [AccountRecord.id], plus the
/// ownership-admin operations that establish or clean up which account a
/// module/note belongs to (steps 42-44). Storage only - hashing,
/// verification and lockout decisions belong to the auth layer.
///
/// Deliberately left out of [BackupRepository]'s export/clear: a backup
/// file must not carry password hashes, and wiping the content must not
/// lock the user out.
class AccountRepository {
  AccountRepository(this._boxes);

  final HiveBoxes _boxes;

  bool get hasAnyAccount => _boxes.accounts.isNotEmpty;

  int get accountCount => _boxes.accounts.length;

  AccountRecord? getAccountById(String id) => _boxes.accounts.get(id);

  /// Usernames are stored lowercased, so the lookup is case-insensitive.
  AccountRecord? getAccountByUsername(String username) {
    final needle = username.trim().toLowerCase();
    for (final account in _boxes.accounts.values) {
      if (account.username == needle) return account;
    }
    return null;
  }

  List<AccountRecord> getAllAccounts() => _boxes.accounts.values.toList();

  /// Writes [account] under its own id, lowercasing the username first so
  /// that [getAccountByUsername] stays reliable whatever the caller passed.
  Result<void> saveAccount(AccountRecord account) {
    account.username = account.username.trim().toLowerCase();
    _boxes.accounts.put(account.id, account);
    return const Ok(null);
  }

  Result<void> deleteAccount(String id) {
    _boxes.accounts.delete(id);
    return const Ok(null);
  }

  // --- Ownership admin (steps 42-44) ---
  //
  // These bypass the owner filter on purpose: they're the machinery that
  // establishes or cleans up ownership itself, not a read through it.

  /// Attaches [ownerId] to every module/note that doesn't have an owner yet
  /// - content written before accounts existed. Called once, right after
  /// the very first account on a device registers, so that device's
  /// pre-existing data has a real owner from then on rather than just
  /// reading as "nobody's" forever. A no-op if the content boxes aren't
  /// open (narrower test setups that never touch them).
  Result<void> claimOrphanedContent(String ownerId) {
    if (!_boxes.contentBoxesOpen) return const Ok(null);
    for (final module in _boxes.modules.values) {
      if (module.ownerId == null) {
        module.ownerId = ownerId;
        module.save();
      }
    }
    for (final note in _boxes.notes.values) {
      if (note.ownerId == null) {
        note.ownerId = ownerId;
        note.save();
      }
    }
    return const Ok(null);
  }

  bool get contentBoxesOpen => _boxes.contentBoxesOpen;

  /// Deletes every module and note owned by [ownerId], leaving other
  /// owners' content untouched. Used by `AuthService.deleteAccount` -
  /// before ownerId existed, deleting an account could only mean wiping
  /// every account's data, which is what this replaces.
  Result<void> deleteContentForOwner(String ownerId) {
    if (!_boxes.contentBoxesOpen) return const Ok(null);
    for (final module in _boxes.modules.values.where((m) => m.ownerId == ownerId).toList()) {
      module.delete();
    }
    for (final note in _boxes.notes.values.where((n) => n.ownerId == ownerId).toList()) {
      note.delete();
    }
    return const Ok(null);
  }

  /// Re-encrypts the modules and notes boxes under [newKey] - an account's
  /// own master key - replacing whatever cipher they were opened with
  /// (the keychain-held key from [HiveBoxes], for every account before this
  /// migration ran). A no-op if the content boxes aren't open; callers are
  /// expected to check [AccountRecord.contentKeyMigratedAt] themselves and
  /// only call this once per account.
  ///
  /// Takes a backup first, same as any other destructive step here. Each
  /// box is re-encrypted into a temporary copy and read back before the
  /// box written under the old cipher is deleted - see [_reEncryptBox].
  Future<Result<void>> migrateContentEncryptionKey(
    Uint8List newKey, {
    required BackupRepository backup,
  }) async {
    if (!_boxes.contentBoxesOpen) return const Ok(null);

    final exported = backup.exportBackupAsJson();
    await writeAutoBackup(exported, reason: 'key-migration');

    // Snapshotting the live, box-bound objects once: a HiveObject can't be
    // stored in two boxes at once, so every box write below needs its own
    // fresh, unbound copy - built from this snapshot, never from an object
    // already written somewhere else.
    final moduleSnapshot = _boxes.modules.values.toList();
    final noteSnapshot = _boxes.notes.values.toList();

    final newCipher = HiveAesCipher(newKey);
    try {
      await _reEncryptBox<Module>(
        HiveBoxes.modulesBoxName,
        newCipher,
        () => moduleSnapshot.map(_cloneModule).toList(),
      );
      await _reEncryptBox<Note>(
        HiveBoxes.notesBoxName,
        newCipher,
        () => noteSnapshot.map(_cloneNote).toList(),
      );
    } on StateError catch (e) {
      return Err(RepositoryError(e.message, cause: e));
    }

    // Later boxes this process opens (e.g. a fresh import's staging box)
    // should match what the content boxes are now encrypted with.
    _boxes.cipher = newCipher;
    return const Ok(null);
  }

  /// A fresh, box-unbound [Module] with the same fields as [m] - task,
  /// tags and attachment lists are reused by reference, since those are
  /// plain values with no box binding of their own.
  Module _cloneModule(Module m) => Module(
        id: m.id,
        title: m.title,
        parentId: m.parentId,
        lastOpenedAt: m.lastOpenedAt,
        iconName: m.iconName,
        description: m.description,
        isProject: m.isProject,
        status: m.status,
        repoUrl: m.repoUrl,
        deadline: m.deadline,
        tasks: m.tasks,
        updatedAt: m.updatedAt,
        ownerId: m.ownerId,
      );

  Note _cloneNote(Note n) => Note(
        id: n.id,
        moduleId: n.moduleId,
        title: n.title,
        content: n.content,
        createdAt: n.createdAt,
        updatedAt: n.updatedAt,
        tags: n.tags,
        aiSource: n.aiSource,
        attachments: n.attachments,
        ownerId: n.ownerId,
      );

  /// Re-encrypts the box named [name] under [newCipher]:
  ///
  /// 1. Writes a fresh set of entries - from [freshEntries], called once
  ///    per box write so the two writes below never share an object - into
  ///    a temporary box opened under [newCipher], and flushes it to disk.
  /// 2. Verification: closes and reopens that temporary box fresh, forcing
  ///    every value to actually decrypt. A wrong key or a corrupted write
  ///    throws here, before anything under the old cipher is touched.
  /// 3. Only once that succeeds: deletes the box written under the old
  ///    cipher, then rewrites the box under its original name with
  ///    [newCipher] and drops the temporary copy.
  Future<void> _reEncryptBox<T extends HiveObject>(
    String name,
    HiveAesCipher newCipher,
    List<T> Function() freshEntries,
  ) async {
    final tempName = '${name}_rekeying';
    if (Hive.isBoxOpen(tempName)) await Hive.box(tempName).close();
    if (await Hive.boxExists(tempName)) await Hive.deleteBoxFromDisk(tempName);

    final tempEntries = freshEntries();
    var tempBox = await Hive.openBox<T>(tempName, encryptionCipher: newCipher);
    await tempBox.addAll(tempEntries);
    await tempBox.flush();
    await tempBox.close();

    tempBox = await Hive.openBox<T>(tempName, encryptionCipher: newCipher);
    final readBack = tempBox.values.length; // forces every value to decrypt
    await tempBox.close();
    await Hive.deleteBoxFromDisk(tempName);
    if (readBack != tempEntries.length) {
      throw StateError('Key migration verification failed for "$name" - old data left in place.');
    }

    await Hive.box<T>(name).close();
    await Hive.deleteBoxFromDisk(name);

    final finalBox = await Hive.openBox<T>(name, encryptionCipher: newCipher);
    await finalBox.addAll(freshEntries());
    await finalBox.flush();
  }
}

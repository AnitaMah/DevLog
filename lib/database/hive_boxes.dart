import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../models/account_record.dart';
import '../models/module.dart';
import '../models/note.dart';
import '../models/note_attachment.dart';
import '../models/project_task.dart';
import '../models/user_model.dart';

/// Opens and holds every Hive box the app's repositories read and write,
/// plus the encryption cipher they were opened with. Extracted from what
/// used to be `DatabaseHelper.init()` so the repositories depend on this
/// instead of reaching for `Hive.box<T>(name)` themselves.
class HiveBoxes {
  static const String modulesBoxName = 'modules';
  static const String userBoxName = 'userBox';
  static const String notesBoxName = 'notes';
  static const String noteDraftsBoxName = 'noteDrafts';
  static const String accountsBoxName = 'accounts';

  /// Holds a pending import's payload and the flag saying whether its swap
  /// into the live boxes finished. See `BackupRepository`.
  static const String importStagingBoxName = 'importStaging';

  static const _secureStorage = FlutterSecureStorage();
  static const _encryptionKeyName = 'hive_encryption_key';

  /// The cipher [open] opened the boxes with, kept so boxes opened later
  /// (the import staging box) match. Null under plain `flutter test`, where
  /// the boxes are opened unencrypted by the test's own setup - passing
  /// null to `encryptionCipher` is the same as not passing it.
  HiveAesCipher? cipher;

  Box<Module> get modules => Hive.box<Module>(modulesBoxName);
  Box<UserModel> get users => Hive.box<UserModel>(userBoxName);
  Box<Note> get notes => Hive.box<Note>(notesBoxName);
  Box get noteDrafts => Hive.box(noteDraftsBoxName);
  Box<AccountRecord> get accounts => Hive.box<AccountRecord>(accountsBoxName);

  /// True once the content boxes [migrateContentEncryptionKey]-style
  /// operations re-encrypt are actually open - false under the narrower
  /// test setups (e.g. auth_service_test.dart) that only open the accounts
  /// box, so ownership-admin helpers can skip themselves instead of
  /// throwing on a box that was never opened.
  bool get contentBoxesOpen =>
      Hive.isBoxOpen(modulesBoxName) && Hive.isBoxOpen(notesBoxName);

  Future<Box> openStagingBox() => Hive.isBoxOpen(importStagingBoxName)
      ? Future.value(Hive.box(importStagingBoxName))
      : Hive.openBox(importStagingBoxName, encryptionCipher: cipher);

  /// Opens every box the app needs, registering adapters first. Mirrors
  /// what used to be `DatabaseHelper.init()`'s box-opening half.
  Future<void> open() async {
    await Hive.initFlutter();
    Hive.registerAdapter(ModuleAdapter());
    Hive.registerAdapter(UserModelAdapter());
    Hive.registerAdapter(NoteAdapter());
    Hive.registerAdapter(NoteAttachmentAdapter());
    Hive.registerAdapter(ProjectTaskAdapter());
    Hive.registerAdapter(AccountRecordAdapter());

    final loadedCipher = await _loadOrCreateCipher();
    cipher = loadedCipher;
    await _openEncryptedBox<Module>(modulesBoxName, loadedCipher);
    await _openEncryptedBox<UserModel>(userBoxName, loadedCipher);
    await _openEncryptedBox<Note>(notesBoxName, loadedCipher);
    await _openEncryptedBox<dynamic>(noteDraftsBoxName, loadedCipher);
    await _openEncryptedBox<AccountRecord>(accountsBoxName, loadedCipher);
  }

  /// The AES key lives in the platform keystore/keychain, not in the Hive
  /// files themselves - losing it (e.g. clearing secure storage without
  /// clearing app data) makes the boxes unreadable.
  Future<HiveAesCipher> _loadOrCreateCipher() async {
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
  Future<Box<T>> _openEncryptedBox<T>(String name, HiveAesCipher cipher) async {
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
}

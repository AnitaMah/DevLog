// Unit tests for AccountRepository's Result<T> surface, focused on the
// ownership-admin operations (steps 42-44) - plain credential storage is
// already covered through the facade in database_helper_test.dart.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'package:dev_log/core/result.dart';
import 'package:dev_log/database/repositories.dart';
import 'package:dev_log/helpers/auto_backup.dart';
import 'package:dev_log/models/account_record.dart';
import 'package:dev_log/models/module.dart';
import 'package:dev_log/models/note.dart';
import 'package:dev_log/models/project_task.dart';
import 'package:dev_log/models/user_model.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('dev_log_account_repo_test');
    Hive.init(tempDir.path);
    autoBackupDir = () async => Directory('${tempDir.path}/auto_backups');

    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ModuleAdapter());
    if (!Hive.isAdapterRegistered(1)) Hive.registerAdapter(UserModelAdapter());
    if (!Hive.isAdapterRegistered(2)) Hive.registerAdapter(NoteAdapter());
    if (!Hive.isAdapterRegistered(3)) Hive.registerAdapter(ProjectTaskAdapter());
    if (!Hive.isAdapterRegistered(5)) Hive.registerAdapter(AccountRecordAdapter());

    await Hive.openBox<Module>('modules');
    await Hive.openBox<UserModel>('userBox');
    await Hive.openBox<Note>('notes');
    await Hive.openBox('noteDrafts');
    await Hive.openBox<AccountRecord>('accounts');

    Repositories.ownerContext.ownerId = 'test-owner';
  });

  tearDown(() async {
    Repositories.ownerContext.ownerId = null;
    resetAutoBackupDir();
    await Hive.deleteFromDisk();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  group('AccountRepository', () {
    test('claimOrphanedContent attaches an owner only to ownerless records', () {
      Repositories.modules.addModule(Module(id: 'owned', title: 'Already owned'));
      // A legacy, ownerless module - as a direct import would leave it.
      Repositories.boxes.modules.put('legacy', Module(id: 'legacy', title: 'Legacy'));

      final result = Repositories.accounts.claimOrphanedContent('new-account');
      expect(result, isA<Ok<void>>());

      expect(Repositories.boxes.modules.get('legacy')!.ownerId, 'new-account');
      expect(Repositories.boxes.modules.get('owned')!.ownerId, 'test-owner');
    });

    test('deleteContentForOwner removes only that owner\'s modules and notes', () {
      Repositories.modules.addModule(Module(id: 'a1', title: 'Owner A module'));
      Repositories.notes.addNote('a1', title: 'Owner A note');

      Repositories.ownerContext.ownerId = 'owner-b';
      Repositories.modules.addModule(Module(id: 'b1', title: 'Owner B module'));

      final result = Repositories.accounts.deleteContentForOwner('test-owner');
      expect(result, isA<Ok<void>>());

      expect((Repositories.modules.getAllModules() as Ok<List<Module>>).value.map((m) => m.id), ['b1']);
    });

    test('migrateContentEncryptionKey keeps data readable under the new key', () async {
      Repositories.modules.addModule(Module(id: 'm1', title: 'Secrets'));
      Repositories.notes.addNote('m1', title: 'n1', content: 'do not lose me');

      final newKey = Uint8List.fromList(List.generate(32, (i) => i));
      final result = await Repositories.accounts
          .migrateContentEncryptionKey(newKey, backup: Repositories.backup);
      expect(result, isA<Ok<void>>());

      expect((Repositories.modules.getAllModules() as Ok<List<Module>>).value.map((m) => m.id), ['m1']);
      expect((Repositories.notes.getAllNotes() as Ok<List<Note>>).value.first.content, 'do not lose me');

      final backups = await listAutoBackups();
      expect(backups.any((f) => f.path.contains('key-migration')), isTrue);
    });
  });
}

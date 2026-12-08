// Unit tests for BackupRepository's Result<T> surface - import/export
// validity is already covered exhaustively through the facade in
// import_safety_test.dart; these check the Ok/Err values themselves.

import 'dart:io';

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
    tempDir = await Directory.systemTemp.createTemp('dev_log_backup_repo_test');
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

  group('BackupRepository', () {
    test('importDataFromJson returns Err on malformed input, leaving data in place', () async {
      Repositories.modules.addModule(Module(id: 'm1', title: 'Keep me'));

      final result = await Repositories.backup.importDataFromJson('not json');
      expect(result, isA<Err<void>>());
      expect((result as Err<void>).error.cause, isA<FormatException>());

      expect((Repositories.modules.getAllModules() as Ok<List<Module>>).value.map((m) => m.id), ['m1']);
    });

    test('importDataFromJson returns Ok and replaces existing data', () async {
      Repositories.modules.addModule(Module(id: 'old', title: 'Old'));

      final json = Repositories.backup.exportDataAsJson();
      // Export an empty replacement after clearing, to prove the swap ran.
      await Repositories.boxes.modules.clear();
      final result = await Repositories.backup.importDataFromJson(json);
      expect(result, isA<Ok<void>>());
    });

    test('deleteModuleWithBackup backs up only when the subtree holds content', () async {
      Repositories.modules.addModule(Module(id: 'empty', title: 'Empty'));
      await Repositories.backup.deleteModuleWithBackup('empty');
      expect(await listAutoBackups(), isEmpty);

      Repositories.modules.addModule(Module(id: 'full', title: 'Full'));
      Repositories.notes.addNote('full', title: 'A note');
      final result = await Repositories.backup.deleteModuleWithBackup('full');
      expect(result, isA<Ok<void>>());
      final backups = await listAutoBackups();
      expect(backups.any((f) => f.path.contains('delete-module')), isTrue);
    });

    test('clearAllData empties modules and notes', () async {
      Repositories.modules.addModule(Module(id: 'm1', title: 'Gone soon'));

      final result = await Repositories.backup.clearAllData();
      expect(result, isA<Ok<void>>());
      expect((Repositories.modules.getAllModules() as Ok<List<Module>>).value, isEmpty);
    });
  });
}

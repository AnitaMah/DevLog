// Unit tests for ModuleRepository's Result<T> surface - the Err paths
// DatabaseHelper's facade used to turn into thrown exceptions are tested
// there already (database_helper_test.dart); these exercise the Ok/Err
// values directly, the way new code reached through Repositories.modules
// is expected to.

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
    tempDir = await Directory.systemTemp.createTemp('dev_log_module_repo_test');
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

  group('ModuleRepository', () {
    test('getAllModules returns Err with no active session', () {
      Repositories.ownerContext.ownerId = null;
      final result = Repositories.modules.getAllModules();
      expect(result, isA<Err<List<Module>>>());
      expect((result as Err<List<Module>>).error.cause, isA<StateError>());
    });

    test('addModule returns Ok on success and the module is readable back', () {
      final result = Repositories.modules.addModule(Module(id: 'm1', title: 'Git'));
      expect(result, isA<Ok<void>>());

      final all = Repositories.modules.getAllModules();
      expect((all as Ok<List<Module>>).value.map((m) => m.id), ['m1']);
    });

    test('addModule returns Err when parentId names no module', () {
      final result = Repositories.modules.addModule(Module(id: 'm1', title: 'Git', parentId: 'missing'));
      expect(result, isA<Err<void>>());
      expect((result as Err<void>).error.cause, isA<ArgumentError>());

      // Nothing was written - the rejected module never lands in the box.
      expect((Repositories.modules.getAllModules() as Ok<List<Module>>).value, isEmpty);
    });

    test('addModule returns Err when parentId is the module itself', () {
      final result = Repositories.modules.addModule(Module(id: 'm1', title: 'Git', parentId: 'm1'));
      expect(result, isA<Err<void>>());
      expect((result as Err<void>).error.cause, isA<ArgumentError>());
    });

    test('deleteModule cascades to submodules and notes', () {
      Repositories.modules.addModule(Module(id: 'parent', title: 'Parent'));
      Repositories.modules.addModule(Module(id: 'child', title: 'Child', parentId: 'parent'));
      Repositories.notes.addNote('child', title: 'Note under child');

      final result = Repositories.modules.deleteModule('parent');
      expect(result, isA<Ok<void>>());
      expect((Repositories.modules.getAllModules() as Ok<List<Module>>).value, isEmpty);
      expect((Repositories.notes.getAllNotes() as Ok<List<Note>>).value, isEmpty);
    });

    test('deleteModule on an already-deleted id is a harmless Ok', () {
      final result = Repositories.modules.deleteModule('does-not-exist');
      expect(result, isA<Ok<void>>());
    });
  });
}

// Unit tests for NoteRepository's Result<T> surface.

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
    tempDir = await Directory.systemTemp.createTemp('dev_log_note_repo_test');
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
    Repositories.modules.addModule(Module(id: 'm1', title: 'Git'));
  });

  tearDown(() async {
    Repositories.ownerContext.ownerId = null;
    resetAutoBackupDir();
    await Hive.deleteFromDisk();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  group('NoteRepository', () {
    test('addNote returns Ok with the created note', () {
      final result = Repositories.notes.addNote('m1', title: 'Rebase');
      expect(result, isA<Ok<Note>>());
      expect((result as Ok<Note>).value.moduleId, 'm1');
    });

    test('addNote returns Err when moduleId names no module', () {
      final result = Repositories.notes.addNote('missing', title: 'Rebase');
      expect(result, isA<Err<Note>>());
      expect((result as Err<Note>).error.cause, isA<ArgumentError>());
      expect((Repositories.notes.getAllNotes() as Ok<List<Note>>).value, isEmpty);
    });

    test('updateNote returns Err when moving to an unknown moduleId', () {
      final note = (Repositories.notes.addNote('m1', title: 'Rebase') as Ok<Note>).value;
      final result = Repositories.notes.updateNote(note, moduleId: 'missing');
      expect(result, isA<Err<void>>());
      expect(note.moduleId, 'm1'); // unchanged
    });

    test('deleteNote on an already-deleted id is a harmless Ok', () {
      final result = Repositories.notes.deleteNote('does-not-exist');
      expect(result, isA<Ok<void>>());
    });

    test('getAllNotes returns Err with no active session', () {
      Repositories.ownerContext.ownerId = null;
      final result = Repositories.notes.getAllNotes();
      expect(result, isA<Err<List<Note>>>());
      expect((result as Err<List<Note>>).error.cause, isA<StateError>());
    });
  });
}

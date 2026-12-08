// Unit tests for seedDemoContent, the Settings "Load demo content" action
// (step 23) that fills the app with the Terminal Dark + Spatial mockup's
// sample modules/notes/projects for visual testing.
//
// Same isolated-Hive-per-test setup as database_helper_test.dart.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'package:dev_log/database/database_helper.dart';
import 'package:dev_log/helpers/auto_backup.dart';
import 'package:dev_log/helpers/demo_content.dart';
import 'package:dev_log/models/account_record.dart';
import 'package:dev_log/models/module.dart';
import 'package:dev_log/models/note.dart';
import 'package:dev_log/models/project_task.dart';
import 'package:dev_log/models/user_model.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('dev_log_demo_test');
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

    DatabaseHelper.activeOwnerId = 'test-owner';
  });

  tearDown(() async {
    DatabaseHelper.activeOwnerId = null;
    resetAutoBackupDir();
    await Hive.deleteFromDisk();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('seeds the three mockup modules with notes and projects', () async {
    await seedDemoContent();

    final roots = DatabaseHelper.getRootModules();
    expect(roots.map((m) => m.title).toSet(), {
      'Flutter застосунок',
      'Backend API',
      'Навчання',
    });

    // Every root module owns at least one note.
    for (final module in roots) {
      expect(DatabaseHelper.getNotesForModule(module.id), isNotEmpty);
    }

    final projects = DatabaseHelper.getProjects();
    expect(projects, hasLength(4));
    // Each project hangs off one of the three root modules, not floating
    // free - matches the mockup's "Flutter застосунок" / "Backend API" /
    // "Навчання" project labels.
    final rootIds = roots.map((m) => m.id).toSet();
    expect(projects.every((p) => rootIds.contains(p.parentId)), isTrue);

    final imported = projects.firstWhere((p) => p.title == 'Імпорт нотаток з Obsidian');
    expect(imported.tasks, hasLength(7));
    expect(imported.tasks.where((t) => t.done).length, 4);

    final ci = projects.firstWhere((p) => p.title == 'Налаштувати CI з перевіркою залежностей');
    expect(ci.status, 'done');
    expect(ci.tasks.every((t) => t.done), isTrue);
  });

  test('is a no-op when the demo modules already exist', () async {
    await seedDemoContent();
    final firstRunCount = DatabaseHelper.getAllModules().length;

    await seedDemoContent();

    expect(DatabaseHelper.getAllModules().length, firstRunCount);
  });
}

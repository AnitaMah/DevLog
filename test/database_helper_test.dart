// Unit tests for DatabaseHelper's module + note CRUD logic.
//
// Uses an isolated, temporary Hive database per test (via Hive.init with a
// fresh temp dir) rather than DatabaseHelper.init() itself, since the latter
// calls Hive.initFlutter() which needs the path_provider plugin — not
// available in plain `flutter test`.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'package:dev_log/database/database_helper.dart';
import 'package:dev_log/helpers/auto_backup.dart';
import 'package:dev_log/models/account_record.dart';
import 'package:dev_log/models/activity_item.dart';
import 'package:dev_log/models/module.dart';
import 'package:dev_log/models/note.dart';
import 'package:dev_log/models/project_task.dart';
import 'package:dev_log/models/user_model.dart';

void main() {
  late Directory tempDir;
  late Directory backupDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('dev_log_db_test');
    Hive.init(tempDir.path);

    // Destructive operations refuse to run unless they can write an
    // automatic backup first, and the real location goes through
    // path_provider - unavailable here. Point it at the test's temp dir.
    backupDir = Directory('${tempDir.path}/auto_backups');
    autoBackupDir = () async => backupDir;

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

    // Every read/write below goes through an owner filter now (steps 42/43)
    // - a single stand-in session, same as AuthService would set on sign-in.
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

  group('Module CRUD', () {
    test('addModule stores a root module', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'C Basics'));

      final all = DatabaseHelper.getAllModules();
      expect(all, hasLength(1));
      expect(all.first.title, 'C Basics');
      expect(all.first.parentId, isNull);
    });

    test('getRootModules excludes modules with a parentId', () async {
      await DatabaseHelper.addModule(Module(id: 'root', title: 'Unix'));
      await DatabaseHelper.addModule(Module(id: 'child', title: 'Shell Basics', parentId: 'root'));

      final roots = DatabaseHelper.getRootModules();
      expect(roots.map((m) => m.id), ['root']);
    });

    test('getSubmodules returns only children of the given parent', () async {
      await DatabaseHelper.addModule(Module(id: 'root', title: 'Git'));
      await DatabaseHelper.addModule(Module(id: 'child1', title: 'Branching', parentId: 'root'));
      await DatabaseHelper.addModule(Module(id: 'child2', title: 'Rebasing', parentId: 'root'));
      await DatabaseHelper.addModule(Module(id: 'unrelated', title: 'Docker'));

      final children = DatabaseHelper.getSubmodules('root');
      expect(children.map((m) => m.id).toSet(), {'child1', 'child2'});
    });

    test('updateModule persists field changes', () async {
      final module = Module(id: 'm1', title: 'Old Title');
      await DatabaseHelper.addModule(module);

      module.title = 'New Title';
      module.description = 'Updated description';
      await DatabaseHelper.updateModule(module);

      final reloaded = DatabaseHelper.getAllModules().first;
      expect(reloaded.title, 'New Title');
      expect(reloaded.description, 'Updated description');
    });

    test('deleteModule cascades to submodules and notes', () async {
      await DatabaseHelper.addModule(Module(id: 'root', title: 'Algorithms'));
      await DatabaseHelper.addModule(Module(id: 'child', title: 'Sorting', parentId: 'root'));
      await DatabaseHelper.addNote('root', title: 'Root note');
      await DatabaseHelper.addNote('child', title: 'Child note');

      await DatabaseHelper.deleteModule('root');

      expect(DatabaseHelper.getAllModules(), isEmpty);
      expect(DatabaseHelper.getAllNotes(), isEmpty);
    });

    test('deleteModule on an already-deleted id is a no-op, not a crash', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Networking'));

      await DatabaseHelper.deleteModule('m1');
      // Second delete of the same id (e.g. a double-tapped delete button,
      // or deleting a submodule that a parent's cascade already removed)
      // should not throw.
      await DatabaseHelper.deleteModule('m1');

      expect(DatabaseHelper.getAllModules(), isEmpty);
    });
  });

  group('Projects', () {
    test('a module is not a project by default', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'C Basics'));

      expect(DatabaseHelper.getProjects(), isEmpty);
    });

    test('getProjects returns only modules marked isProject', () async {
      final project = Module(id: 'p1', title: 'My App', isProject: true);
      await DatabaseHelper.addModule(project);
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'C Basics'));

      final projects = DatabaseHelper.getProjects();
      expect(projects.map((m) => m.id), ['p1']);
    });

    test('project fields (status, repoUrl, deadline, tasks) persist via updateModule', () async {
      final module = Module(id: 'p1', title: 'My App', isProject: true);
      await DatabaseHelper.addModule(module);

      final deadline = DateTime(2026, 12, 1);
      module.status = 'done';
      module.repoUrl = 'https://example.com/repo';
      module.deadline = deadline;
      module.tasks.add(ProjectTask(title: 'Write README'));
      await DatabaseHelper.updateModule(module);

      final reloaded = DatabaseHelper.getProjects().first;
      expect(reloaded.status, 'done');
      expect(reloaded.repoUrl, 'https://example.com/repo');
      expect(reloaded.deadline, deadline);
      expect(reloaded.tasks, hasLength(1));
      expect(reloaded.tasks.first.title, 'Write README');
      expect(reloaded.tasks.first.done, isFalse);
    });

    test('a module saved before project fields existed reads back with safe defaults', () async {
      // Simulates a real pre-existing record: written with the old Module
      // shape (no HiveFields 7-11 at all), not just unset in a newer shape.
      await DatabaseHelper.importDataFromJson('''
      {
        "version": 1, "exportedAt": "2024-01-01T00:00:00.000",
        "modules": [{"id": "old1", "title": "Old Module", "parentId": null, "lastOpenedAt": null, "iconName": "folder", "description": ""}],
        "notes": []
      }
      ''');

      final module = DatabaseHelper.getAllModules().first;
      expect(module.isProject, isFalse);
      expect(module.status, 'in_progress');
      expect(module.repoUrl, isNull);
      expect(module.deadline, isNull);
      expect(module.tasks, isEmpty);
    });
  });

  group('Note CRUD', () {
    test('addNote links a note to its module', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Python'));
      final note = await DatabaseHelper.addNote('m1', title: 'Loops', content: 'for/while');

      expect(note.moduleId, 'm1');
      expect(note.title, 'Loops');
      expect(note.content, 'for/while');
    });

    test('getNotesForModule only returns notes for that module', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Python'));
      await DatabaseHelper.addModule(Module(id: 'm2', title: 'Dart'));
      await DatabaseHelper.addNote('m1', title: 'Note A');
      await DatabaseHelper.addNote('m2', title: 'Note B');

      final notesForM1 = DatabaseHelper.getNotesForModule('m1');
      expect(notesForM1, hasLength(1));
      expect(notesForM1.first.title, 'Note A');
    });

    test('getNotesCountForModule matches actual note count', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Web'));
      await DatabaseHelper.addNote('m1');
      await DatabaseHelper.addNote('m1');
      await DatabaseHelper.addNote('m1');

      expect(DatabaseHelper.getNotesCountForModule('m1'), 3);
    });

    test('updateNote changes title/content and bumps updatedAt', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Docker'));
      final note = await DatabaseHelper.addNote('m1', title: 'Draft', content: 'wip');
      final originalUpdatedAt = note.updatedAt;

      await Future.delayed(const Duration(milliseconds: 5));
      await DatabaseHelper.updateNote(note, title: 'Final', content: 'done');

      expect(note.title, 'Final');
      expect(note.content, 'done');
      expect(note.updatedAt.isAfter(originalUpdatedAt), isTrue);
    });

    test('deleteNote removes it from storage', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Systeme'));
      final note = await DatabaseHelper.addNote('m1', title: 'Temp');

      await DatabaseHelper.deleteNote(note.id);

      expect(DatabaseHelper.getNotesForModule('m1'), isEmpty);
    });

    test('deleteNote on an already-deleted id is a no-op, not a crash', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Systeme'));
      final note = await DatabaseHelper.addNote('m1', title: 'Temp');

      await DatabaseHelper.deleteNote(note.id);
      // Second delete of the same id (e.g. a double-tapped delete button)
      // should not throw.
      await DatabaseHelper.deleteNote(note.id);

      expect(DatabaseHelper.getNotesForModule('m1'), isEmpty);
    });

    test('deleteNote also clears any pending draft for that note', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Systeme'));
      final note = await DatabaseHelper.addNote('m1', title: 'Temp');
      await DatabaseHelper.saveDraft(note.id, title: 'Temp draft', content: 'wip', tags: const []);

      await DatabaseHelper.deleteNote(note.id);

      expect(DatabaseHelper.getDraft(note.id), isNull);
    });
  });

  group('Note drafts', () {
    test('saveDraft then getDraft round-trips title/content/tags', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Rust'));
      final note = await DatabaseHelper.addNote('m1', title: 'Ownership');

      await DatabaseHelper.saveDraft(note.id,
          title: 'Ownership (edited)', content: 'borrow checker notes', tags: ['rust', 'wip']);

      final draft = DatabaseHelper.getDraft(note.id);
      expect(draft, isNotNull);
      expect(draft!['title'], 'Ownership (edited)');
      expect(draft['content'], 'borrow checker notes');
      expect(draft['tags'], ['rust', 'wip']);
    });

    test('getDraft returns null when no draft was ever saved', () async {
      expect(DatabaseHelper.getDraft('no-such-note'), isNull);
    });

    test('clearDraft removes a saved draft', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Rust'));
      final note = await DatabaseHelper.addNote('m1', title: 'Ownership');
      await DatabaseHelper.saveDraft(note.id, title: 'x', content: 'y', tags: const []);

      await DatabaseHelper.clearDraft(note.id);

      expect(DatabaseHelper.getDraft(note.id), isNull);
    });

    test('saveDraft overwrites a previous draft for the same note', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Rust'));
      final note = await DatabaseHelper.addNote('m1', title: 'Ownership');

      await DatabaseHelper.saveDraft(note.id, title: 'First', content: 'a', tags: const []);
      await DatabaseHelper.saveDraft(note.id, title: 'Second', content: 'b', tags: const []);

      final draft = DatabaseHelper.getDraft(note.id);
      expect(draft!['title'], 'Second');
      expect(draft['content'], 'b');
    });

    test('clearAllData also clears note drafts', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Rust'));
      final note = await DatabaseHelper.addNote('m1', title: 'Ownership');
      await DatabaseHelper.saveDraft(note.id, title: 'x', content: 'y', tags: const []);

      await DatabaseHelper.clearAllData();

      expect(DatabaseHelper.getDraft(note.id), isNull);
    });
  });

  group('Tags', () {
    test('addNote stores tags on the note', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Git'));
      final note = await DatabaseHelper.addNote('m1', title: 'Rebase', tags: ['git', 'advanced']);

      expect(note.tags, containsAll(['git', 'advanced']));
    });

    test('updateNote can replace a note\'s tags', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Git'));
      final note = await DatabaseHelper.addNote('m1', tags: ['old']);

      await DatabaseHelper.updateNote(note, tags: ['new', 'shiny']);

      expect(note.tags, ['new', 'shiny']);
    });

    test('getAllTagsWithCounts aggregates and sorts by popularity', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Git'));
      await DatabaseHelper.addNote('m1', tags: ['git', 'basics']);
      await DatabaseHelper.addNote('m1', tags: ['git']);
      await DatabaseHelper.addNote('m1', tags: ['git', 'basics']);

      final counts = DatabaseHelper.getAllTagsWithCounts();

      expect(counts.first.key, 'git');
      expect(counts.first.value, 3);
      expect(counts.firstWhere((e) => e.key == 'basics').value, 2);
    });

    test('getNotesByTag returns only notes with that tag', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Git'));
      await DatabaseHelper.addNote('m1', title: 'A', tags: ['git']);
      await DatabaseHelper.addNote('m1', title: 'B', tags: ['docker']);

      final tagged = DatabaseHelper.getNotesByTag('git');

      expect(tagged, hasLength(1));
      expect(tagged.first.title, 'A');
    });
  });

  group('Activity', () {
    test('getRecentActivity sorts notes and modules together by recency', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Rust'));
      await Future.delayed(const Duration(milliseconds: 5));
      final note = await DatabaseHelper.addNote('m1', title: 'Ownership');
      await Future.delayed(const Duration(milliseconds: 5));
      final module = DatabaseHelper.getAllModules().first;
      module.description = 'Updated';
      await DatabaseHelper.updateModule(module);

      final activity = DatabaseHelper.getRecentActivity();

      // One entry per record (its latest change), not one per edit: the
      // module was both created and later updated, but only its newest
      // timestamp - from the update - appears.
      expect(activity.map((a) => a.id), [module.id, note.id]);
      expect(activity[0].type, ActivityType.module);
      expect(activity[1].type, ActivityType.note);
      expect(activity[1].title, 'Ownership');
      expect(activity[1].moduleId, 'm1');
    });

    test('getRecentActivity respects limit', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Go'));
      for (var i = 0; i < 5; i++) {
        await DatabaseHelper.addNote('m1', title: 'Note $i');
      }

      expect(DatabaseHelper.getRecentActivity(limit: 3), hasLength(3));
    });

    test('a module never created/edited through DatabaseHelper has no activity', () async {
      // Simulates a record written before Module.updatedAt existed.
      await DatabaseHelper.importDataFromJson('''
      {
        "version": 1, "exportedAt": "2024-01-01T00:00:00.000",
        "modules": [{"id": "old1", "title": "Old Module", "parentId": null}],
        "notes": []
      }
      ''');

      expect(DatabaseHelper.getRecentActivity(), isEmpty);
    });

    test('addModule counts creation as activity', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Zig'));

      final activity = DatabaseHelper.getRecentActivity();
      expect(activity, hasLength(1));
      expect(activity.first.type, ActivityType.module);
      expect(activity.first.id, 'm1');
    });

    test('getRecentActivity moduleId filter includes that module and its notes only', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Haskell'));
      await DatabaseHelper.addModule(Module(id: 'm2', title: 'Elixir'));
      await DatabaseHelper.addNote('m1', title: 'Monads');
      await DatabaseHelper.addNote('m2', title: 'Processes');

      final activity = DatabaseHelper.getRecentActivity(moduleId: 'm1');

      expect(activity.every((a) => a.moduleId == 'm1'), isTrue);
      expect(activity.any((a) => a.title == 'Monads'), isTrue);
      expect(activity.any((a) => a.title == 'Processes'), isFalse);
    });

    test('getRecentActivity tag filter matches tagged notes and excludes modules', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Clojure'));
      await DatabaseHelper.addNote('m1', title: 'Tagged', tags: ['lisp']);
      await DatabaseHelper.addNote('m1', title: 'Untagged');

      final activity = DatabaseHelper.getRecentActivity(tag: 'lisp');

      expect(activity.map((a) => a.title), ['Tagged']);
    });

    test('getRecentActivity after/before bound the timestamp range', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Erlang'));
      final early = await DatabaseHelper.addNote('m1', title: 'Early');
      await Future.delayed(const Duration(milliseconds: 5));
      final cutoff = DateTime.now();
      await Future.delayed(const Duration(milliseconds: 5));
      await DatabaseHelper.addNote('m1', title: 'Late');

      final activity = DatabaseHelper.getRecentActivity(after: cutoff);

      expect(activity.any((a) => a.title == 'Early'), isFalse);
      expect(activity.any((a) => a.title == 'Late'), isTrue);
      expect(early.updatedAt.isBefore(cutoff), isTrue);
    });
  });

  group('AI source', () {
    test('addNote stores aiSource on the note', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Chats'));
      final note = await DatabaseHelper.addNote('m1', title: 'Convo', aiSource: 'claude');

      expect(note.aiSource, 'claude');
    });

    test('updateNote can set aiSource', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Chats'));
      final note = await DatabaseHelper.addNote('m1', title: 'Convo');

      await DatabaseHelper.updateNote(note, aiSource: 'gemini');

      expect(note.aiSource, 'gemini');
    });

    test('a note created with no aiSource stays null', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Chats'));
      final note = await DatabaseHelper.addNote('m1', title: 'Regular note');

      expect(note.aiSource, isNull);
    });
  });

  group('Export / Import', () {
    test('exportData captures every module and note field', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Git', description: 'vcs'));
      await DatabaseHelper.addNote('m1', title: 'Rebase', content: 'body', tags: ['git']);

      final data = DatabaseHelper.exportData();

      expect(data['modules'], hasLength(1));
      expect(data['notes'], hasLength(1));
      expect((data['modules'] as List).first['title'], 'Git');
      expect((data['notes'] as List).first['tags'], ['git']);
    });

    test('exportData strips control characters from note title/content/tags', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Git'));
      await DatabaseHelper.addNote('m1',
          title: 'Bad\x1B[31mtitle', content: 'line1\nline2\x00\x07', tags: ['ta\x1Bg']);

      final note = (DatabaseHelper.exportData()['notes'] as List).first as Map;

      expect(note['title'], 'Bad[31mtitle');
      expect(note['content'], 'line1\nline2');
      expect(note['tags'], ['tag']);
    });

    test('exportData captures aiSource', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Chats'));
      await DatabaseHelper.addNote('m1', title: 'Convo', aiSource: 'claude');

      final data = DatabaseHelper.exportData();

      expect((data['notes'] as List).first['aiSource'], 'claude');
    });

    test('exportData captures project fields', () async {
      final deadline = DateTime(2026, 12, 1);
      await DatabaseHelper.addModule(Module(
        id: 'p1',
        title: 'My App',
        isProject: true,
        status: 'done',
        repoUrl: 'https://example.com/repo',
        deadline: deadline,
        tasks: [ProjectTask(title: 'Ship it', done: true)],
      ));

      final data = DatabaseHelper.exportData();
      final module = (data['modules'] as List).first as Map;
      expect(module['isProject'], isTrue);
      expect(module['status'], 'done');
      expect(module['repoUrl'], 'https://example.com/repo');
      expect(module['deadline'], deadline.toIso8601String());
      expect(module['tasks'], [{'title': 'Ship it', 'done': true, 'dueDate': null}]);
    });

    test('exportData captures a task\'s due date', () async {
      final dueDate = DateTime(2026, 12, 12);
      await DatabaseHelper.addModule(Module(
        id: 'p1',
        title: 'My App',
        isProject: true,
        tasks: [ProjectTask(title: 'Ship it', dueDate: dueDate)],
      ));

      final data = DatabaseHelper.exportData();
      final module = (data['modules'] as List).first as Map;
      expect(module['tasks'], [{'title': 'Ship it', 'done': false, 'dueDate': dueDate.toIso8601String()}]);
    });

    test('importDataFromJson round-trips through exportDataAsJson', () async {
      final deadline = DateTime(2026, 12, 1);
      await DatabaseHelper.addModule(Module(id: 'root', title: 'C', description: 'lang'));
      await DatabaseHelper.addModule(Module(id: 'child', title: 'Pointers', parentId: 'root'));
      await DatabaseHelper.addModule(Module(
        id: 'proj',
        title: 'My App',
        isProject: true,
        status: 'planning',
        repoUrl: 'https://example.com/repo',
        deadline: deadline,
        tasks: [ProjectTask(title: 'Write README', dueDate: DateTime(2026, 12, 12))],
      ));
      await DatabaseHelper.addNote('root', title: 'Intro', content: 'hi', tags: ['c', 'basics'], aiSource: 'gemini');

      final json = DatabaseHelper.exportDataAsJson();

      await DatabaseHelper.clearAllData();
      expect(DatabaseHelper.getAllModules(), isEmpty);

      await DatabaseHelper.importDataFromJson(json);

      final modules = DatabaseHelper.getAllModules();
      final notes = DatabaseHelper.getAllNotes();
      expect(modules, hasLength(3));
      expect(notes, hasLength(1));
      expect(modules.firstWhere((m) => m.id == 'child').parentId, 'root');
      expect(notes.first.tags, ['c', 'basics']);
      expect(notes.first.aiSource, 'gemini');

      final project = modules.firstWhere((m) => m.id == 'proj');
      expect(project.isProject, isTrue);
      expect(project.status, 'planning');
      expect(project.repoUrl, 'https://example.com/repo');
      expect(project.deadline, deadline);
      expect(project.tasks, hasLength(1));
      expect(project.tasks.first.title, 'Write README');
      expect(project.tasks.first.dueDate, DateTime(2026, 12, 12));
    });

    test('importDataFromJson replaces existing data rather than merging', () async {
      await DatabaseHelper.addModule(Module(id: 'old', title: 'Old module'));
      final json = DatabaseHelper.exportDataAsJson(); // captures only 'old'

      await DatabaseHelper.addModule(Module(id: 'new', title: 'New module'));
      await DatabaseHelper.importDataFromJson(json);

      final modules = DatabaseHelper.getAllModules();
      expect(modules.map((m) => m.id), ['old']);
    });

    test('importDataFromJson rejects malformed input', () async {
      expect(
        () => DatabaseHelper.importDataFromJson('{"foo": "bar"}'),
        throwsFormatException,
      );
    });

    test('importDataFromJson tolerates export files from before aiSource existed', () async {
      // Simulates a real export produced by an older build of the app: no
      // "aiSource" key in the note map at all.
      const legacyJson = '''
      {
        "version": 1, "exportedAt": "2024-01-01T00:00:00.000",
        "modules": [{"id": "m1", "title": "Old", "parentId": null, "lastOpenedAt": null, "iconName": "folder", "description": ""}],
        "notes": [{"id": "n1", "moduleId": "m1", "title": "Old note", "content": "hi", "createdAt": "2024-01-01T00:00:00.000", "updatedAt": "2024-01-01T00:00:00.000", "tags": []}]
      }
      ''';

      await DatabaseHelper.importDataFromJson(legacyJson);

      expect(DatabaseHelper.getAllNotes().first.aiSource, isNull);
    });
  });

  group('Backup', () {
    test('exportBackupData includes everything exportData does, plus the user profile', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Notes'));
      await DatabaseHelper.saveThemePreference(true);
      final user = Hive.box<UserModel>('userBox').getAt(0)!;
      user.name = 'Ada';
      user.email = 'ada@example.com';
      await user.save();

      final data = DatabaseHelper.exportBackupData();
      expect(data['modules'], hasLength(1));
      expect(data['user'], {
        'name': 'Ada',
        'email': 'ada@example.com',
        'avatarPath': user.avatarPath,
        'isDarkMode': true,
      });
    });

    test('exportBackupData reports a null user when no profile exists yet', () async {
      final data = DatabaseHelper.exportBackupData();
      expect(data['user'], isNull);
    });

    test('exportBackupAsJson produces valid, re-decodable JSON', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Notes'));
      final decoded = jsonDecode(DatabaseHelper.exportBackupAsJson());
      expect(decoded['modules'], hasLength(1));
    });

    test('restoreBackupFromJson round-trips modules, notes, and the user profile', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Old module'));
      await DatabaseHelper.addNote('m1', title: 'Old note');
      await DatabaseHelper.saveThemePreference(false);
      final user = Hive.box<UserModel>('userBox').getAt(0)!;
      user.name = 'Ada';
      user.email = 'ada@example.com';
      await user.save();

      final json = DatabaseHelper.exportBackupAsJson();

      await DatabaseHelper.clearAllData();
      await Hive.box<UserModel>('userBox').clear();
      await DatabaseHelper.addModule(Module(id: 'new', title: 'New module'));

      await DatabaseHelper.restoreBackupFromJson(json);

      expect(DatabaseHelper.getAllModules().map((m) => m.id), ['m1']);
      expect(DatabaseHelper.getAllNotes().first.title, 'Old note');
      final restoredUser = Hive.box<UserModel>('userBox').getAt(0)!;
      expect(restoredUser.name, 'Ada');
      expect(restoredUser.email, 'ada@example.com');
      expect(restoredUser.isDarkMode, isFalse);
    });

    test('restoreBackupFromJson leaves the profile untouched when the backup has none', () async {
      await DatabaseHelper.saveThemePreference(true);
      final json = DatabaseHelper.exportDataAsJson(); // no 'user' key at all

      await DatabaseHelper.restoreBackupFromJson(json);

      expect(Hive.box<UserModel>('userBox').getAt(0)!.isDarkMode, isTrue);
    });

    test('restoreBackupFromJson rejects malformed input', () async {
      expect(
        () => DatabaseHelper.restoreBackupFromJson('{"foo": "bar"}'),
        throwsFormatException,
      );
    });
  });

  group('clearAllData', () {
    test('removes every module and note', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Git'));
      await DatabaseHelper.addModule(Module(id: 'm2', title: 'Docker'));
      await DatabaseHelper.addNote('m1', title: 'A');
      await DatabaseHelper.addNote('m2', title: 'B');

      await DatabaseHelper.clearAllData();

      expect(DatabaseHelper.getAllModules(), isEmpty);
      expect(DatabaseHelper.getAllNotes(), isEmpty);
    });
  });

  group('AccountRecord storage', () {
    AccountRecord account(String id, String username) => AccountRecord(
          id: id,
          username: username,
          kdfSalt: Uint8List.fromList(List.filled(AccountRecord.saltLengthBytes, 1)),
          passwordHash: Uint8List.fromList(List.filled(32, 2)),
          kdfParams: AccountRecord.defaultKdfParams,
        );

    test('saveAccount round-trips every credential field', () async {
      final locked = DateTime(2026, 12, 2, 10, 30);
      final record = account('a1', 'ada')
        ..failedAttempts = 3
        ..lockedUntil = locked;

      await DatabaseHelper.saveAccount(record);

      final stored = DatabaseHelper.getAccountById('a1')!;
      expect(stored.username, 'ada');
      expect(stored.kdfSalt, hasLength(AccountRecord.saltLengthBytes));
      expect(stored.passwordHash, hasLength(32));
      expect(stored.kdfParams['algorithm'], 'pbkdf2-hmac-sha256');
      expect(stored.failedAttempts, 3);
      expect(stored.lockedUntil, locked);
      expect(stored.createdAt, isNotNull);
      expect(stored.lastLoginAt, isNull);
    });

    test('saveAccount keys by id, so a second save updates in place', () async {
      await DatabaseHelper.saveAccount(account('a1', 'ada'));
      final again = DatabaseHelper.getAccountById('a1')!..failedAttempts = 1;
      await DatabaseHelper.saveAccount(again);

      expect(DatabaseHelper.accountCount, 1);
      expect(DatabaseHelper.getAccountById('a1')!.failedAttempts, 1);
    });

    test('getAccountByUsername ignores case and surrounding space', () async {
      await DatabaseHelper.saveAccount(account('a1', '  Ada  '));

      expect(DatabaseHelper.getAccountByUsername('ADA')?.id, 'a1');
      expect(DatabaseHelper.getAccountByUsername('ada ')?.id, 'a1');
      expect(DatabaseHelper.getAccountByUsername('grace'), isNull);
    });

    test('isLockedAt only holds until lockedUntil passes', () {
      final record = account('a1', 'ada')
        ..lockedUntil = DateTime(2026, 12, 2, 10, 30);

      expect(record.isLockedAt(DateTime(2026, 12, 2, 10, 29)), isTrue);
      expect(record.isLockedAt(DateTime(2026, 12, 2, 10, 31)), isFalse);
      expect(account('a2', 'grace').isLockedAt(DateTime.now()), isFalse);
    });

    test('accounts survive clearAllData and stay out of the export', () async {
      await DatabaseHelper.saveAccount(account('a1', 'ada'));
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Git'));

      final exported = DatabaseHelper.exportDataAsJson();
      await DatabaseHelper.clearAllData();

      expect(exported, isNot(contains('ada')));
      expect(exported, isNot(contains('passwordHash')));
      expect(DatabaseHelper.getAccountById('a1'), isNotNull);
    });

    test('deleteAccount removes just that record', () async {
      await DatabaseHelper.saveAccount(account('a1', 'ada'));
      await DatabaseHelper.saveAccount(account('a2', 'grace'));

      await DatabaseHelper.deleteAccount('a1');

      expect(DatabaseHelper.getAllAccounts().map((a) => a.id), ['a2']);
      expect(DatabaseHelper.hasAnyAccount, isTrue);
    });
  });

  group('Ownership (steps 42-44)', () {
    test('addModule and addNote stamp ownerId from the active session', () async {
      final module = Module(id: 'm1', title: 'Git');
      await DatabaseHelper.addModule(module);
      final note = await DatabaseHelper.addNote('m1', title: 'Rebase');

      expect(module.ownerId, 'test-owner');
      expect(note.ownerId, 'test-owner');
    });

    test('every read throws without an active session instead of going empty', () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Git'));
      DatabaseHelper.activeOwnerId = null;

      expect(() => DatabaseHelper.getAllModules(), throwsStateError);
      expect(() => DatabaseHelper.getAllNotes(), throwsStateError);
      expect(() => DatabaseHelper.getRootModules(), throwsStateError);
      expect(() => DatabaseHelper.getRecentActivity(), throwsStateError);
    });

    test('reads only see the active owner\'s own content', () async {
      DatabaseHelper.activeOwnerId = 'owner-a';
      await DatabaseHelper.addModule(Module(id: 'a1', title: 'Owner A module'));
      await DatabaseHelper.addNote('a1', title: 'Owner A note');

      DatabaseHelper.activeOwnerId = 'owner-b';
      await DatabaseHelper.addModule(Module(id: 'b1', title: 'Owner B module'));

      expect(DatabaseHelper.getAllModules().map((m) => m.id), ['b1']);
      expect(DatabaseHelper.getAllNotes(), isEmpty);

      DatabaseHelper.activeOwnerId = 'owner-a';
      expect(DatabaseHelper.getAllModules().map((m) => m.id), ['a1']);
      expect(DatabaseHelper.getAllNotes().map((n) => n.title), ['Owner A note']);
    });

    test('a legacy record with no owner is visible to whoever is signed in', () async {
      // Simulates data imported before ownerId existed - the import pipeline
      // builds Module/Note straight from the file, never through addModule.
      await DatabaseHelper.importDataFromJson('''
      {
        "version": 1, "exportedAt": "2024-01-01T00:00:00.000",
        "modules": [{"id": "legacy", "title": "Legacy module", "parentId": null}],
        "notes": []
      }
      ''');

      DatabaseHelper.activeOwnerId = 'whoever-is-signed-in';
      expect(DatabaseHelper.getAllModules().map((m) => m.id), ['legacy']);
    });

    test('claimOrphanedContent attaches an owner only to ownerless records', () async {
      await DatabaseHelper.importDataFromJson('''
      {
        "version": 1, "exportedAt": "2024-01-01T00:00:00.000",
        "modules": [{"id": "legacy", "title": "Legacy module", "parentId": null}],
        "notes": []
      }
      ''');
      await DatabaseHelper.addModule(Module(id: 'owned', title: 'Already owned'));

      await DatabaseHelper.claimOrphanedContent('new-account');

      DatabaseHelper.activeOwnerId = 'new-account';
      expect(DatabaseHelper.getAllModules().firstWhere((m) => m.id == 'legacy').ownerId,
          'new-account');

      DatabaseHelper.activeOwnerId = 'test-owner';
      expect(DatabaseHelper.getAllModules().firstWhere((m) => m.id == 'owned').ownerId,
          'test-owner'); // untouched - it already had an owner
    });

    test('deleteContentForOwner removes only that owner\'s modules and notes', () async {
      DatabaseHelper.activeOwnerId = 'owner-a';
      await DatabaseHelper.addModule(Module(id: 'a1', title: 'Owner A module'));
      await DatabaseHelper.addNote('a1', title: 'Owner A note');

      DatabaseHelper.activeOwnerId = 'owner-b';
      await DatabaseHelper.addModule(Module(id: 'b1', title: 'Owner B module'));

      await DatabaseHelper.deleteContentForOwner('owner-a');

      expect(DatabaseHelper.getAllModules().map((m) => m.id), ['b1']);

      DatabaseHelper.activeOwnerId = 'owner-a';
      expect(DatabaseHelper.getAllModules(), isEmpty);
      expect(DatabaseHelper.getAllNotes(), isEmpty);
    });

    test('migrateContentEncryptionKey backs up, re-encrypts, and keeps data readable',
        () async {
      await DatabaseHelper.addModule(Module(id: 'm1', title: 'Secrets'));
      await DatabaseHelper.addNote('m1', title: 'n1', content: 'do not lose me');

      final newKey = Uint8List.fromList(List.generate(32, (i) => i));
      await DatabaseHelper.migrateContentEncryptionKey(newKey);

      expect(DatabaseHelper.getAllModules().map((m) => m.id), ['m1']);
      expect(DatabaseHelper.getAllNotes().first.content, 'do not lose me');

      final backups = await listAutoBackups();
      expect(backups.any((f) => f.path.contains('key-migration')), isTrue);
    });

    test('migrateContentEncryptionKey is a no-op when the content boxes are not open',
        () async {
      await Hive.box<Module>('modules').close();
      await Hive.box<Note>('notes').close();

      // Would throw trying to read a closed box if this didn't bail out early.
      await DatabaseHelper.migrateContentEncryptionKey(
        Uint8List.fromList(List.generate(32, (i) => i)),
      );

      await Hive.openBox<Module>('modules');
      await Hive.openBox<Note>('notes');
    });
  });
}

// Import safety: the malformed-export corpus, the guarantee that a failed
// import changes nothing, the automatic backup taken before anything
// destructive, and the replay of an import interrupted mid-swap.
//
// Same isolated-temp-Hive setup as database_helper_test.dart, for the same
// reason: DatabaseHelper.init() needs path_provider, which plain
// `flutter test` doesn't provide.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'package:dev_log/database/database_helper.dart';
import 'package:dev_log/helpers/auto_backup.dart';
import 'package:dev_log/helpers/export_schema.dart';
import 'package:dev_log/models/account_record.dart';
import 'package:dev_log/models/module.dart';
import 'package:dev_log/models/note.dart';
import 'package:dev_log/models/project_task.dart';
import 'package:dev_log/models/user_model.dart';

/// A minimal valid export, which each corpus entry breaks in exactly one
/// way - so a rejection can only be blamed on the thing being tested.
String validExport({String modules = '', String notes = '', int version = 1}) => jsonEncode({
      'version': version,
      'exportedAt': '2026-01-01T00:00:00.000',
      'modules': modules.isEmpty ? <Object?>[] : jsonDecode(modules),
      'notes': notes.isEmpty ? <Object?>[] : jsonDecode(notes),
    });

const String _goodModule = '[{"id": "m1", "title": "Git"}]';
const String _goodNote =
    '[{"id": "n1", "moduleId": "m1", "title": "Rebasing", "content": "hi", "tags": ["vcs"]}]';

void main() {
  late Directory tempDir;
  late Directory backupDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('dev_log_import_test');
    Hive.init(tempDir.path);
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
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  /// Puts one module and one note in the live boxes, so every rejection
  /// test can check that the existing data is still there afterwards.
  Future<void> seedExistingData() async {
    await DatabaseHelper.addModule(Module(id: 'keep', title: 'Existing module'));
    await DatabaseHelper.addNote('keep', title: 'Existing note', content: 'do not lose me');
  }

  void expectSeedIntact() {
    expect(DatabaseHelper.getAllModules().map((m) => m.id), ['keep']);
    expect(DatabaseHelper.getAllNotes().map((n) => n.title), ['Existing note']);
  }

  group('malformed-export corpus', () {
    // Each entry is a file that must be rejected. The assertion is the
    // same for all of them, and it is the one that matters: the import
    // throws *and* the data that was already there is untouched.
    final corpus = <String, String>{
      // --- Not a document we can read at all ---
      'truncated JSON': '{"version": 1, "modules": [{"id": "m1",',
      'empty file': '',
      'plain text': 'this is not an export',
      'root is an array': '[]',
      'root is a string': '"export"',

      // --- version ---
      'missing version': '{"modules": [], "notes": []}',
      'version as a string': '{"version": "1", "modules": [], "notes": []}',
      'version zero': '{"version": 0, "modules": [], "notes": []}',
      'version from a newer build': '{"version": 2, "modules": [], "notes": []}',

      // --- top-level shape ---
      'missing modules key': '{"version": 1, "notes": []}',
      'missing notes key': '{"version": 1, "modules": []}',
      'modules is an object': '{"version": 1, "modules": {}, "notes": []}',
      'notes is a number': '{"version": 1, "modules": [], "notes": 7}',

      // --- module records: wrong types ---
      'module entry is a string': '{"version": 1, "modules": ["m1"], "notes": []}',
      'module missing id': '{"version": 1, "modules": [{"title": "Git"}], "notes": []}',
      'module id is a number':
          '{"version": 1, "modules": [{"id": 7, "title": "Git"}], "notes": []}',
      'module id is empty':
          '{"version": 1, "modules": [{"id": "", "title": "Git"}], "notes": []}',
      'module missing title': '{"version": 1, "modules": [{"id": "m1"}], "notes": []}',
      'module title is a list':
          '{"version": 1, "modules": [{"id": "m1", "title": []}], "notes": []}',
      'isProject is a string':
          '{"version": 1, "modules": [{"id": "m1", "title": "Git", "isProject": "yes"}], "notes": []}',
      'deadline is not a date':
          '{"version": 1, "modules": [{"id": "m1", "title": "Git", "deadline": "soon"}], "notes": []}',
      'deadline is a number':
          '{"version": 1, "modules": [{"id": "m1", "title": "Git", "deadline": 1700000000}], "notes": []}',
      'tasks is a string':
          '{"version": 1, "modules": [{"id": "m1", "title": "Git", "tasks": "none"}], "notes": []}',
      'task missing title':
          '{"version": 1, "modules": [{"id": "m1", "title": "Git", "tasks": [{"done": true}]}], "notes": []}',
      'task done is a string':
          '{"version": 1, "modules": [{"id": "m1", "title": "Git", "tasks": [{"title": "x", "done": "no"}]}], "notes": []}',

      // --- module graph ---
      'duplicate module id':
          '{"version": 1, "modules": [{"id": "m1", "title": "A"}, {"id": "m1", "title": "B"}], "notes": []}',
      'parentId names a module that is not in the file':
          '{"version": 1, "modules": [{"id": "m1", "title": "A", "parentId": "ghost"}], "notes": []}',
      'parentId cycle between two modules':
          '{"version": 1, "modules": [{"id": "a", "title": "A", "parentId": "b"}, {"id": "b", "title": "B", "parentId": "a"}], "notes": []}',
      'module is its own parent':
          '{"version": 1, "modules": [{"id": "a", "title": "A", "parentId": "a"}], "notes": []}',
      'parentId is a number':
          '{"version": 1, "modules": [{"id": "m1", "title": "A", "parentId": 3}], "notes": []}',

      // --- note records ---
      'note entry is a number':
          '{"version": 1, "modules": [{"id": "m1", "title": "Git"}], "notes": [3]}',
      'orphan note - module not in the file':
          '{"version": 1, "modules": [], "notes": [{"id": "n1", "moduleId": "ghost", "title": "T"}]}',
      'note missing moduleId':
          '{"version": 1, "modules": [{"id": "m1", "title": "Git"}], "notes": [{"id": "n1", "title": "T"}]}',
      'duplicate note id':
          '{"version": 1, "modules": [{"id": "m1", "title": "Git"}], "notes": [{"id": "n1", "moduleId": "m1", "title": "A"}, {"id": "n1", "moduleId": "m1", "title": "B"}]}',
      'note content is a list':
          '{"version": 1, "modules": [{"id": "m1", "title": "Git"}], "notes": [{"id": "n1", "moduleId": "m1", "title": "T", "content": []}]}',
      'tags is a string':
          '{"version": 1, "modules": [{"id": "m1", "title": "Git"}], "notes": [{"id": "n1", "moduleId": "m1", "title": "T", "tags": "vcs"}]}',
      'a tag is a number':
          '{"version": 1, "modules": [{"id": "m1", "title": "Git"}], "notes": [{"id": "n1", "moduleId": "m1", "title": "T", "tags": ["ok", 3]}]}',
      'createdAt is garbage':
          '{"version": 1, "modules": [{"id": "m1", "title": "Git"}], "notes": [{"id": "n1", "moduleId": "m1", "title": "T", "createdAt": "yesterday"}]}',

      // --- backup-only block ---
      'user block is a string':
          '{"version": 1, "modules": [], "notes": [], "user": "ada"}',
      'user isDarkMode is a string':
          '{"version": 1, "modules": [], "notes": [], "user": {"isDarkMode": "yes"}}',
    };

    corpus.forEach((name, json) {
      test('rejects $name, leaving existing data in place', () async {
        await seedExistingData();

        await expectLater(
          () => DatabaseHelper.importDataFromJson(json),
          throwsFormatException,
        );
        expectSeedIntact();
      });
    });

    test('rejects a file with more records than the cap', () async {
      await seedExistingData();
      final modules = [
        for (var i = 0; i <= kMaxExportRecords; i++) {'id': 'm$i', 'title': 'M$i'}
      ];
      final json = jsonEncode({'version': 1, 'modules': modules, 'notes': <Object?>[]});

      await expectLater(() => DatabaseHelper.importDataFromJson(json), throwsFormatException);
      expectSeedIntact();
    });

    test('rejects an oversized file without parsing it', () async {
      await seedExistingData();
      final json = '{"version": 1, "modules": [], "notes": [], "pad": "'
          '${'x' * kMaxExportBytes}"}';

      await expectLater(() => DatabaseHelper.importDataFromJson(json), throwsFormatException);
      expectSeedIntact();
    });

    test('rejects a note with more tags than the cap', () async {
      await seedExistingData();
      final json = jsonEncode({
        'version': 1,
        'modules': [
          {'id': 'm1', 'title': 'Git'}
        ],
        'notes': [
          {
            'id': 'n1',
            'moduleId': 'm1',
            'title': 'T',
            'tags': [for (var i = 0; i <= kMaxTagsPerNote; i++) 't$i'],
          }
        ],
      });

      await expectLater(() => DatabaseHelper.importDataFromJson(json), throwsFormatException);
      expectSeedIntact();
    });

    test('the failure names the field it choked on', () {
      expect(
        () => parseExport(validExport(modules: '[{"id": "m1", "title": 7}]')),
        throwsA(isA<ExportFormatException>()
            .having((e) => e.path, 'path', 'modules[0].title')
            .having((e) => e.detail, 'detail', contains('expected a string'))),
      );
    });
  });

  group('a failed import leaves the database alone', () {
    test('a bad record at the end of an otherwise valid file changes nothing', () async {
      await seedExistingData();

      // The old importer cleared both boxes and then started casting, so a
      // single bad record this far in emptied the database. Everything is
      // validated before the first write now.
      final modules = [
        for (var i = 0; i < 500; i++) {'id': 'm$i', 'title': 'Module $i'}
      ];
      final notes = [
        for (var i = 0; i < 499; i++) {'id': 'n$i', 'moduleId': 'm$i', 'title': 'Note $i'},
        {'id': 'bad', 'moduleId': 'm0', 'title': 'Note', 'tags': [42]},
      ];
      final json = jsonEncode({'version': 1, 'modules': modules, 'notes': notes});

      await expectLater(() => DatabaseHelper.importDataFromJson(json), throwsFormatException);
      expectSeedIntact();
    });

    test('a rejected restore leaves the profile alone too', () async {
      await DatabaseHelper.saveThemePreference(false);
      final user = Hive.box<UserModel>('userBox').getAt(0)!;
      user.name = 'Ada';
      await user.save();

      await expectLater(
        () => DatabaseHelper.restoreBackupFromJson(
          '{"version": 1, "modules": [], "notes": [], "user": {"name": 3}}',
        ),
        throwsFormatException,
      );

      expect(Hive.box<UserModel>('userBox').getAt(0)!.name, 'Ada');
      expect(Hive.box<UserModel>('userBox').getAt(0)!.isDarkMode, isFalse);
    });

    test('a valid import still replaces everything', () async {
      await seedExistingData();

      await DatabaseHelper.importDataFromJson(
        validExport(modules: _goodModule, notes: _goodNote),
      );

      expect(DatabaseHelper.getAllModules().map((m) => m.id), ['m1']);
      expect(DatabaseHelper.getAllNotes().single.tags, ['vcs']);
    });

    test('a valid import leaves nothing staged behind', () async {
      await DatabaseHelper.importDataFromJson(validExport(modules: _goodModule));

      expect(Hive.box('importStaging').isEmpty, isTrue);
    });
  });

  group('automatic backup before anything destructive', () {
    test('import backs up what it is about to replace', () async {
      await seedExistingData();

      await DatabaseHelper.importDataFromJson(validExport(modules: _goodModule));

      final backups = await listAutoBackups();
      expect(backups, hasLength(1));
      final restored = jsonDecode(backups.single.readAsStringSync()) as Map<String, dynamic>;
      expect((restored['modules'] as List).single['id'], 'keep');
      expect((restored['notes'] as List).single['content'], 'do not lose me');
    });

    test('the backup it writes is one Restore can read back', () async {
      await seedExistingData();
      await DatabaseHelper.importDataFromJson(validExport(modules: _goodModule));
      final backup = (await listAutoBackups()).single.readAsStringSync();

      await DatabaseHelper.restoreBackupFromJson(backup);

      expect(DatabaseHelper.getAllModules().map((m) => m.id), ['keep']);
      expect(DatabaseHelper.getAllNotes().single.title, 'Existing note');
    });

    test('clearAllData backs up first', () async {
      await seedExistingData();

      await DatabaseHelper.clearAllData();

      expect(DatabaseHelper.getAllModules(), isEmpty);
      final backups = await listAutoBackups();
      expect(backups, hasLength(1));
      expect(backups.single.path, contains('devlog-auto-clear-'));
    });

    test('a cascade delete with content under it backs up first', () async {
      await DatabaseHelper.addModule(Module(id: 'root', title: 'Root'));
      await DatabaseHelper.addNote('root', title: 'Child note');

      await DatabaseHelper.deleteModule('root');

      expect(DatabaseHelper.getAllModules(), isEmpty);
      final backups = await listAutoBackups();
      expect(backups, hasLength(1));
      expect(backups.single.path, contains('devlog-auto-delete-module-'));
    });

    test('deleting an empty module does not spend a backup', () async {
      // The folder/chat importers delete a freshly created empty module to
      // roll themselves back when the user cancels; there is nothing there
      // to lose, and these copies are kept in a window of five.
      await DatabaseHelper.addModule(Module(id: 'empty', title: 'Empty'));

      await DatabaseHelper.deleteModule('empty');

      expect(DatabaseHelper.getAllModules(), isEmpty);
      expect(await listAutoBackups(), isEmpty);
    });

    test('nothing is deleted when the backup cannot be written', () async {
      await seedExistingData();
      // A regular file where the backup directory should be, so creating
      // it fails - the stand-in for a full disk or a revoked permission.
      final blocker = File('${tempDir.path}/blocked');
      await blocker.writeAsString('not a directory');
      autoBackupDir = () async => Directory('${blocker.path}/auto_backups');

      await expectLater(() => DatabaseHelper.clearAllData(), throwsA(isA<FileSystemException>()));
      await expectLater(
        () => DatabaseHelper.importDataFromJson(validExport(modules: _goodModule)),
        throwsA(isA<FileSystemException>()),
      );

      expectSeedIntact();
    });

    test('only the newest backups are kept', () async {
      await seedExistingData();
      for (var i = 0; i < kAutoBackupsKept + 3; i++) {
        await writeAutoBackup('{"round": $i}', reason: 'clear');
      }

      expect(await listAutoBackups(), hasLength(kAutoBackupsKept));
    });

    test('unrelated files in the backup directory are left alone', () async {
      await backupDir.create(recursive: true);
      final stranger = File('${backupDir.path}/my-own-notes.json');
      await stranger.writeAsString('{}');

      for (var i = 0; i < kAutoBackupsKept + 3; i++) {
        await writeAutoBackup('{"round": $i}', reason: 'clear');
      }

      expect(stranger.existsSync(), isTrue);
      expect(await listAutoBackups(), hasLength(kAutoBackupsKept));
    });
  });

  group('an import interrupted mid-swap', () {
    /// Reproduces a process death between "clear the live boxes" and
    /// "refill them": the payload is staged and marked pending, and the
    /// live boxes are empty.
    Future<void> stageInterruptedImport(String json, {bool restoreUser = false}) async {
      final staging = await Hive.openBox('importStaging');
      await staging.putAll({'payload': json, 'restoreUser': restoreUser, 'pending': true});
      await Hive.box<Module>('modules').clear();
      await Hive.box<Note>('notes').clear();
    }

    test('is replayed from the staged payload', () async {
      await stageInterruptedImport(validExport(modules: _goodModule, notes: _goodNote));

      await DatabaseHelper.finishInterruptedImport();

      expect(DatabaseHelper.getAllModules().map((m) => m.id), ['m1']);
      expect(DatabaseHelper.getAllNotes().map((n) => n.id), ['n1']);
      expect(Hive.box('importStaging').isEmpty, isTrue);
    });

    test('replays a backup restore with its profile', () async {
      final backup = jsonEncode({
        'version': 1,
        'modules': jsonDecode(_goodModule),
        'notes': <Object?>[],
        'user': {'name': 'Ada', 'email': 'ada@example.com', 'isDarkMode': false},
      });
      await stageInterruptedImport(backup, restoreUser: true);

      await DatabaseHelper.finishInterruptedImport();

      expect(Hive.box<UserModel>('userBox').getAt(0)!.name, 'Ada');
      expect(Hive.box<UserModel>('userBox').getAt(0)!.isDarkMode, isFalse);
    });

    test('a staged payload that was never marked pending is discarded', () async {
      await DatabaseHelper.addModule(Module(id: 'live', title: 'Live'));
      final staging = await Hive.openBox('importStaging');
      await staging.putAll({'payload': validExport(modules: _goodModule), 'pending': false});

      await DatabaseHelper.finishInterruptedImport();

      expect(DatabaseHelper.getAllModules().map((m) => m.id), ['live']);
      expect(staging.isEmpty, isTrue);
    });

    test('a damaged staged payload is dropped instead of blocking startup', () async {
      await stageInterruptedImport('{"version": 1, "modules": [{"id":');

      await DatabaseHelper.finishInterruptedImport();

      expect(Hive.box('importStaging').isEmpty, isTrue);
    });

    test('nothing staged is a no-op', () async {
      await DatabaseHelper.addModule(Module(id: 'live', title: 'Live'));

      await DatabaseHelper.finishInterruptedImport();

      expect(DatabaseHelper.getAllModules().map((m) => m.id), ['live']);
    });
  });

  group('valid files the validator must keep accepting', () {
    test('an export from before aiSource existed', () async {
      await DatabaseHelper.importDataFromJson('''
      {
        "version": 1, "exportedAt": "2024-01-01T00:00:00.000",
        "modules": [{"id": "m1", "title": "Old", "parentId": null, "lastOpenedAt": null, "iconName": "folder", "description": ""}],
        "notes": [{"id": "n1", "moduleId": "m1", "title": "Old note", "content": "hi", "createdAt": "2024-01-01T00:00:00.000", "updatedAt": "2024-01-01T00:00:00.000", "tags": []}]
      }
      ''');

      expect(DatabaseHelper.getAllNotes().single.aiSource, isNull);
    });

    test('a module with no project fields at all', () async {
      await DatabaseHelper.importDataFromJson(validExport(modules: '[{"id": "m1", "title": "A"}]'));

      final module = DatabaseHelper.getAllModules().single;
      expect(module.isProject, isFalse);
      expect(module.status, 'in_progress');
      expect(module.tasks, isEmpty);
      expect(module.iconName, 'folder');
    });

    test('a round trip through exportDataAsJson', () async {
      await DatabaseHelper.addModule(Module(id: 'root', title: 'C'));
      await DatabaseHelper.addModule(Module(id: 'child', title: 'Pointers', parentId: 'root'));
      await DatabaseHelper.addModule(Module(
        id: 'proj',
        title: 'My App',
        isProject: true,
        deadline: DateTime(2026, 12, 1),
        tasks: [ProjectTask(title: 'Write README', dueDate: DateTime(2026, 12, 12))],
      ));
      await DatabaseHelper.addNote('root', title: 'Intro', tags: ['c'], aiSource: 'gemini');

      final json = DatabaseHelper.exportDataAsJson();
      await DatabaseHelper.importDataFromJson(json);

      expect(DatabaseHelper.getAllModules(), hasLength(3));
      expect(DatabaseHelper.getAllNotes().single.aiSource, 'gemini');
      final project = DatabaseHelper.getAllModules().firstWhere((m) => m.id == 'proj');
      expect(project.tasks.single.dueDate, DateTime(2026, 12, 12));
    });

    test('a deep but acyclic module chain', () async {
      final modules = [
        {'id': 'm0', 'title': 'M0'},
        for (var i = 1; i < 200; i++) {'id': 'm$i', 'title': 'M$i', 'parentId': 'm${i - 1}'},
      ];

      await DatabaseHelper.importDataFromJson(
        jsonEncode({'version': 1, 'modules': modules, 'notes': <Object?>[]}),
      );

      expect(DatabaseHelper.getAllModules(), hasLength(200));
    });
  });
}

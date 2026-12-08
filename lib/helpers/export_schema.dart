import 'dart:convert';

import '../models/module.dart';
import '../models/note.dart';
import '../models/project_task.dart';

/// The export format this build writes, and the newest one it can read.
/// An export carrying a higher version was written by a newer build whose
/// shape we can't assume anything about, so it's rejected rather than
/// half-read.
const int kExportSchemaVersion = 1;

/// Caps on a single export file. These are not about taste - an import
/// builds every record in memory before it touches storage, so an
/// unbounded file is an out-of-memory crash, and a Hive box can't be
/// rolled back once the process dies mid-write.
const int kMaxExportBytes = 32 * 1024 * 1024; // 32 MB of JSON text
const int kMaxExportRecords = 50000; // modules + notes
const int kMaxTasksPerModule = 2000;
const int kMaxTagsPerNote = 500;
const int kMaxTitleLength = 2000;
const int kMaxContentLength = 2 * 1024 * 1024; // 2 MB per note body

/// A [FormatException] that names the field it failed on, so an import
/// failure is debuggable from the message alone. Still a FormatException,
/// since every existing caller catches it as one.
class ExportFormatException extends FormatException {
  ExportFormatException(this.path, this.detail) : super('$path: $detail');

  /// Dotted path to the offending value, e.g. `notes[3].moduleId`.
  final String path;

  /// What was wrong with it, in one phrase.
  final String detail;

  @override
  String toString() => 'Invalid DevLog export at $path: $detail';
}

/// The user profile block that only a *backup* file carries (plain
/// "Export data" leaves it out).
class ValidatedUser {
  const ValidatedUser({
    required this.name,
    required this.email,
    required this.avatarPath,
    required this.isDarkMode,
  });

  final String? name;
  final String? email;
  final String? avatarPath;
  final bool isDarkMode;
}

/// A fully validated export: every record already built as a real [Module]
/// or [Note], every reference checked. Holding one of these means the
/// import can proceed without any further casting or parsing - which is
/// what lets the write phase be short enough to be worth calling atomic.
class ValidatedExport {
  const ValidatedExport({
    required this.version,
    required this.modules,
    required this.notes,
    this.user,
  });

  final int version;
  final List<Module> modules;
  final List<Note> notes;

  /// Null when the file is a plain export rather than a full backup, or
  /// when a backup was taken before any profile existed.
  final ValidatedUser? user;

  int get recordCount => modules.length + notes.length;
}

/// Parses and fully validates a DevLog export or backup file, returning
/// ready-to-store records. Throws [ExportFormatException] (a
/// [FormatException]) on anything unexpected: a truncated or non-object
/// document, a missing or unreadable `version`, a wrong type anywhere, a
/// duplicate id, a note whose module isn't in the file, a `parentId` cycle,
/// or a file past the caps above.
///
/// Nothing here touches storage, so a rejected file leaves the app exactly
/// as it was.
ValidatedExport parseExport(String jsonStr) {
  if (jsonStr.length > kMaxExportBytes) {
    throw ExportFormatException(
      'file',
      'too large to import (${jsonStr.length} characters, limit $kMaxExportBytes)',
    );
  }

  final root = _asMap(_decode(jsonStr), 'file');
  final version = _requiredInt(root, 'version', 'version');
  if (version < 1 || version > kExportSchemaVersion) {
    throw ExportFormatException(
      'version',
      'unsupported export version $version (this build reads 1..$kExportSchemaVersion)',
    );
  }

  final modulesJson = _requiredList(root, 'modules', 'modules');
  final notesJson = _requiredList(root, 'notes', 'notes');

  final total = modulesJson.length + notesJson.length;
  if (total > kMaxExportRecords) {
    throw ExportFormatException(
      'file',
      'too many records ($total, limit $kMaxExportRecords)',
    );
  }

  final modules = <Module>[];
  final parentOf = <String, String?>{};
  for (var i = 0; i < modulesJson.length; i++) {
    final module = _readModule(modulesJson[i], 'modules[$i]');
    if (parentOf.containsKey(module.id)) {
      throw ExportFormatException('modules[$i].id', 'duplicate module id "${module.id}"');
    }
    parentOf[module.id] = module.parentId;
    modules.add(module);
  }

  // Every parentId has to name a module in this same file, and following
  // those links has to terminate. Both are checked before anything is
  // written: an unknown parent means an unreachable module, and a cycle
  // makes a cascade delete recurse forever.
  for (var i = 0; i < modules.length; i++) {
    _checkModuleAncestry(modules[i], parentOf, 'modules[$i]');
  }

  final notes = <Note>[];
  final seenNoteIds = <String>{};
  for (var i = 0; i < notesJson.length; i++) {
    final path = 'notes[$i]';
    final note = _readNote(notesJson[i], path);
    if (!seenNoteIds.add(note.id)) {
      throw ExportFormatException('$path.id', 'duplicate note id "${note.id}"');
    }
    if (!parentOf.containsKey(note.moduleId)) {
      throw ExportFormatException(
        '$path.moduleId',
        'orphan note - no module "${note.moduleId}" in this file',
      );
    }
    notes.add(note);
  }

  return ValidatedExport(
    version: version,
    modules: modules,
    notes: notes,
    user: _readUser(root['user'], 'user'),
  );
}

/// Decodes [jsonStr], turning a truncated or otherwise unparseable
/// document into an [ExportFormatException] like every other failure here.
Object? _decode(String jsonStr) {
  try {
    return jsonDecode(jsonStr);
  } on FormatException catch (e) {
    throw ExportFormatException('file', 'not valid JSON (${e.message})');
  }
}

/// Walks [module]'s parent chain, rejecting an unknown parent or a cycle.
/// Bounded by the number of modules, so a self-referencing chain can't
/// spin: by then it has to have revisited an id.
void _checkModuleAncestry(Module module, Map<String, String?> parentOf, String path) {
  final seen = <String>{module.id};
  var current = module.parentId;
  while (current != null) {
    if (!parentOf.containsKey(current)) {
      throw ExportFormatException(
        '$path.parentId',
        'parent module "$current" is not in this file',
      );
    }
    if (!seen.add(current)) {
      throw ExportFormatException(
        '$path.parentId',
        'parentId cycle through module "$current"',
      );
    }
    current = parentOf[current];
  }
}

Module _readModule(Object? entry, String path) {
  final map = _asMap(entry, path);
  return Module(
    id: _requiredId(map, 'id', path),
    title: _requiredString(map, 'title', path, maxLength: kMaxTitleLength),
    parentId: _optionalId(map, 'parentId', path),
    lastOpenedAt: _optionalDate(map, 'lastOpenedAt', path),
    iconName: _optionalString(map, 'iconName', path, maxLength: kMaxTitleLength) ?? 'folder',
    description: _optionalString(map, 'description', path, maxLength: kMaxContentLength) ?? '',
    isProject: _optionalBool(map, 'isProject', path) ?? false,
    status: _optionalString(map, 'status', path, maxLength: kMaxTitleLength) ?? 'in_progress',
    repoUrl: _optionalString(map, 'repoUrl', path, maxLength: kMaxTitleLength),
    deadline: _optionalDate(map, 'deadline', path),
    updatedAt: _optionalDate(map, 'updatedAt', path),
    tasks: _readTasks(map['tasks'], '$path.tasks'),
  );
}

List<ProjectTask> _readTasks(Object? value, String path) {
  if (value == null) return [];
  final list = _asList(value, path);
  if (list.length > kMaxTasksPerModule) {
    throw ExportFormatException(path, 'too many tasks (${list.length}, limit $kMaxTasksPerModule)');
  }
  final tasks = <ProjectTask>[];
  for (var i = 0; i < list.length; i++) {
    final itemPath = '$path[$i]';
    final map = _asMap(list[i], itemPath);
    tasks.add(ProjectTask(
      title: _requiredString(map, 'title', itemPath, maxLength: kMaxTitleLength),
      done: _optionalBool(map, 'done', itemPath) ?? false,
      dueDate: _optionalDate(map, 'dueDate', itemPath),
    ));
  }
  return tasks;
}

Note _readNote(Object? entry, String path) {
  final map = _asMap(entry, path);
  return Note(
    id: _requiredId(map, 'id', path),
    moduleId: _requiredId(map, 'moduleId', path),
    title: _requiredString(map, 'title', path, maxLength: kMaxTitleLength),
    content: _optionalString(map, 'content', path, maxLength: kMaxContentLength) ?? '',
    createdAt: _optionalDate(map, 'createdAt', path),
    updatedAt: _optionalDate(map, 'updatedAt', path),
    tags: _readTags(map['tags'], '$path.tags'),
    aiSource: _optionalString(map, 'aiSource', path, maxLength: kMaxTitleLength),
  );
}

List<String> _readTags(Object? value, String path) {
  if (value == null) return [];
  final list = _asList(value, path);
  if (list.length > kMaxTagsPerNote) {
    throw ExportFormatException(path, 'too many tags (${list.length}, limit $kMaxTagsPerNote)');
  }
  final tags = <String>[];
  for (var i = 0; i < list.length; i++) {
    final tag = list[i];
    if (tag is! String) {
      throw ExportFormatException('$path[$i]', 'expected a string tag, got ${_typeName(tag)}');
    }
    if (tag.length > kMaxTitleLength) {
      throw ExportFormatException('$path[$i]', 'tag too long (${tag.length} characters)');
    }
    tags.add(tag);
  }
  return tags;
}

ValidatedUser? _readUser(Object? value, String path) {
  if (value == null) return null;
  final map = _asMap(value, path);
  return ValidatedUser(
    name: _optionalString(map, 'name', path, maxLength: kMaxTitleLength),
    email: _optionalString(map, 'email', path, maxLength: kMaxTitleLength),
    avatarPath: _optionalString(map, 'avatarPath', path, maxLength: kMaxTitleLength),
    isDarkMode: _optionalBool(map, 'isDarkMode', path) ?? true,
  );
}

// --- Typed readers ---
//
// Every one of these replaces what used to be a bare `as` cast. The point
// is not only that they throw a useful message instead of a TypeError, but
// that they all throw *before* the write phase starts.

Map<String, Object?> _asMap(Object? value, String path) {
  if (value is! Map) {
    throw ExportFormatException(path, 'expected an object, got ${_typeName(value)}');
  }
  final out = <String, Object?>{};
  for (final entry in value.entries) {
    if (entry.key is! String) {
      throw ExportFormatException(path, 'expected string keys, got ${_typeName(entry.key)}');
    }
    out[entry.key as String] = entry.value;
  }
  return out;
}

List<Object?> _asList(Object? value, String path) {
  if (value is! List) {
    throw ExportFormatException(path, 'expected an array, got ${_typeName(value)}');
  }
  return value;
}

List<Object?> _requiredList(Map<String, Object?> map, String key, String path) {
  if (!map.containsKey(key)) {
    throw ExportFormatException(path, 'missing - this is not a DevLog export file');
  }
  return _asList(map[key], path);
}

int _requiredInt(Map<String, Object?> map, String key, String path) {
  final value = map[key];
  if (value == null) {
    throw ExportFormatException(path, 'missing - this is not a DevLog export file');
  }
  if (value is! int) {
    throw ExportFormatException(path, 'expected an integer, got ${_typeName(value)}');
  }
  return value;
}

String _requiredString(
  Map<String, Object?> map,
  String key,
  String path, {
  required int maxLength,
}) {
  final value = map[key];
  if (value == null) {
    throw ExportFormatException('$path.$key', 'missing');
  }
  if (value is! String) {
    throw ExportFormatException('$path.$key', 'expected a string, got ${_typeName(value)}');
  }
  if (value.length > maxLength) {
    throw ExportFormatException(
      '$path.$key',
      'too long (${value.length} characters, limit $maxLength)',
    );
  }
  return value;
}

String? _optionalString(
  Map<String, Object?> map,
  String key,
  String path, {
  required int maxLength,
}) {
  if (map[key] == null) return null;
  return _requiredString(map, key, path, maxLength: maxLength);
}

/// An id has to be a non-empty string: an empty one would silently collide
/// with every other empty one and make `moduleId` lookups meaningless.
String _requiredId(Map<String, Object?> map, String key, String path) {
  final value = _requiredString(map, key, path, maxLength: kMaxTitleLength);
  if (value.isEmpty) {
    throw ExportFormatException('$path.$key', 'must not be empty');
  }
  return value;
}

String? _optionalId(Map<String, Object?> map, String key, String path) {
  if (map[key] == null) return null;
  return _requiredId(map, key, path);
}

bool? _optionalBool(Map<String, Object?> map, String key, String path) {
  final value = map[key];
  if (value == null) return null;
  if (value is! bool) {
    throw ExportFormatException('$path.$key', 'expected true or false, got ${_typeName(value)}');
  }
  return value;
}

DateTime? _optionalDate(Map<String, Object?> map, String key, String path) {
  final value = map[key];
  if (value == null) return null;
  if (value is! String) {
    throw ExportFormatException(
      '$path.$key',
      'expected an ISO-8601 date string, got ${_typeName(value)}',
    );
  }
  final parsed = DateTime.tryParse(value);
  if (parsed == null) {
    throw ExportFormatException('$path.$key', 'not an ISO-8601 date: "$value"');
  }
  return parsed;
}

String _typeName(Object? value) {
  if (value == null) return 'null';
  if (value is String) return 'a string';
  if (value is bool) return 'a boolean';
  if (value is num) return 'a number';
  if (value is List) return 'an array';
  if (value is Map) return 'an object';
  return value.runtimeType.toString();
}

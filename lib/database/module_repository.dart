import '../core/result.dart';
import '../models/module.dart';
import '../models/note.dart';
import 'hive_boxes.dart';
import 'note_repository.dart';
import 'owner_context.dart';
import 'record_index.dart';

/// Module storage: CRUD plus the submodule/project queries, scoped to the
/// signed-in owner. Every read throws (via [Result.err]) when there's no
/// active session, rather than silently reading as "no data yet".
///
/// Takes [NoteRepository] so a module's cascade delete can remove its notes
/// too, without `BackupRepository` (which wraps deletion with an automatic
/// backup) needing to reach into both repositories' internals itself.
class ModuleRepository {
  ModuleRepository(this._boxes, this._owner, this._notes);

  final HiveBoxes _boxes;
  final OwnerContext _owner;
  final NoteRepository _notes;

  /// Groups every module by ownerId/parentId/isProject, so the collection
  /// queries below look ids up instead of scanning `_boxes.modules.values`.
  /// `ownerId` is included because an owner's view also includes ownerless
  /// (pre-account) content - see [OwnerContext.isOwnedBy].
  late final RecordIndex<Module> _index =
      RecordIndex<Module>(() => _boxes.modules, idOf: (m) => m.id);
  late final GroupIndex<Module, String?> _byOwner = _index.groupBy((m) => m.ownerId);
  late final GroupIndex<Module, String?> _byParent = _index.groupBy((m) => m.parentId);
  late final GroupIndex<Module, bool> _byIsProject = _index.groupBy((m) => m.isProject);

  Set<String> _ownedModuleIds(String owner) => {..._byOwner.idsFor(owner), ..._byOwner.idsFor(null)};

  List<Module> _resolveModules(Iterable<String> ids) =>
      [for (final id in ids) if (_index.byId(id) != null) _index.byId(id) as Module];

  Result<String> _requireOwnerId() {
    final id = _owner.ownerId;
    if (id == null) {
      const message = 'No active session: cannot read module/note data without a signed-in account.';
      return Err(RepositoryError(message, cause: StateError(message)));
    }
    return Ok(id);
  }

  Result<List<Module>> getAllModules() => _requireOwnerId().when(
        ok: (owner) => Ok(_resolveModules(_ownedModuleIds(owner))),
        err: Err.new,
      );

  Result<List<Module>> getRootModules() => _requireOwnerId().when(
        ok: (owner) =>
            Ok(_resolveModules(_ownedModuleIds(owner).intersection(_byParent.idsFor(null)))),
        err: Err.new,
      );

  /// Submodules are just [Module]s whose parentId points at [parentId].
  Result<List<Module>> getSubmodules(String parentId) => _requireOwnerId().when(
        ok: (owner) =>
            Ok(_resolveModules(_ownedModuleIds(owner).intersection(_byParent.idsFor(parentId)))),
        err: Err.new,
      );

  Result<List<Module>> getProjects() => _requireOwnerId().when(
        ok: (owner) =>
            Ok(_resolveModules(_ownedModuleIds(owner).intersection(_byIsProject.idsFor(true)))),
        err: Err.new,
      );

  /// Looks up a module by id, or null if it doesn't exist (e.g. it was
  /// already deleted by a concurrent action) or isn't visible to the active
  /// owner. Deliberately returns null rather than throwing on a missing
  /// module - only a missing *session* is an [Err] here.
  ///
  /// [addModule] and a fresh import key the box by the module's own id, so
  /// the common case is a single keyed [Box.get] rather than a scan. A
  /// record written before that (still keyed by Hive's auto-increment
  /// index) falls back to the linear search below.
  Result<Module?> findModule(String moduleId) => _requireOwnerId().when(
        ok: (owner) {
          final direct = _boxes.modules.get(moduleId);
          if (direct != null && direct.id == moduleId) {
            return Ok(_owner.isOwnedBy(direct.ownerId) ? direct : null);
          }
          for (final m in _boxes.modules.values) {
            if (m.id == moduleId && _owner.isOwnedBy(m.ownerId)) return Ok(m);
          }
          return const Ok(null);
        },
        err: Err.new,
      );

  /// Rejects [parentId] if it doesn't name a module that exists (and is
  /// visible to the active owner), or if it's [moduleId] itself - the only
  /// cycle a single write can introduce (a longer cycle would need an
  /// existing parentId to change, and [Module.parentId] is immutable after
  /// creation). A longer cycle is still rejected at import time by
  /// `parseExport`'s ancestry check.
  RepositoryError? _checkParentId(String? parentId, {required String moduleId}) {
    if (parentId == null) return null;
    if (parentId == moduleId) {
      const message = 'a module cannot be its own parent';
      return RepositoryError(message, cause: ArgumentError.value(parentId, 'parentId', message));
    }
    final found = findModule(parentId);
    if (found is Err<Module?>) return found.error;
    if ((found as Ok<Module?>).value == null) {
      final message = 'no such module "$parentId"';
      return RepositoryError(message, cause: ArgumentError.value(parentId, 'parentId', message));
    }
    return null;
  }

  Result<void> addModule(Module module) {
    final parentError = _checkParentId(module.parentId, moduleId: module.id);
    if (parentError != null) return Err(parentError);

    return _requireOwnerId().when(
      ok: (owner) {
        // Counts module creation as activity too, same as a note's
        // updatedAt being set at construction - without this a freshly
        // created module would be invisible to recent-activity queries
        // until its first edit.
        module.updatedAt ??= DateTime.now();
        module.ownerId = owner;
        _boxes.modules.put(module.id, module);
        _index.put(module.id, module);
        return const Ok(null);
      },
      err: Err.new,
    );
  }

  Result<void> updateModule(Module module) {
    module.updatedAt = DateTime.now();
    module.save();
    _index.put(module.key, module);
    return const Ok(null);
  }

  /// Deletes [moduleId] and everything under it - submodules and their
  /// notes included. Pure deletion, no backup: `BackupRepository` wraps
  /// this with an automatic backup first when the subtree holds anything.
  Result<void> deleteModule(String moduleId) {
    final found = findModule(moduleId);
    if (found is Err<Module?>) return Err(found.error);
    if ((found as Ok<Module?>).value == null) return const Ok(null); // already deleted

    _deleteModuleTree(moduleId, <String>{});
    return const Ok(null);
  }

  /// The recursive half of [deleteModule].
  ///
  /// [visited] carries every module id already descended into on this call
  /// stack. `parseExport` already rejects a parentId cycle at import time,
  /// so this should never fire in practice - but it's the only thing
  /// standing between a cycle that gets in some other way (a bug elsewhere,
  /// a hand-edited Hive file) and infinite recursion, so it checks rather
  /// than assumes.
  void _deleteModuleTree(String moduleId, Set<String> visited) {
    if (!visited.add(moduleId)) return; // already being deleted up the stack

    final found = findModule(moduleId);
    if (found is! Ok<Module?> || found.value == null) return;
    final module = found.value!;

    final children = getSubmodules(moduleId);
    if (children is Ok<List<Module>>) {
      for (final child in children.value) {
        _deleteModuleTree(child.id, visited);
      }
    }
    final notes = _notes.getNotesForModule(moduleId);
    if (notes is Ok<List<Note>>) {
      for (final note in notes.value) {
        _notes.deleteNote(note.id);
      }
    }
    final key = module.key;
    module.delete();
    _index.remove(key);
  }
}

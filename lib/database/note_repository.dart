import '../core/result.dart';
import '../helpers/attachment_storage.dart';
import '../helpers/id_generator.dart';
import '../models/note.dart';
import '../models/note_attachment.dart';
import 'hive_boxes.dart';
import 'owner_context.dart';
import 'record_index.dart';

/// Note storage: CRUD, tags, attachments and drafts, scoped to the
/// signed-in owner. Every read throws (via [Result.err]) when there's no
/// active session, rather than silently reading as "no data yet".
class NoteRepository {
  NoteRepository(this._boxes, this._owner);

  final HiveBoxes _boxes;
  final OwnerContext _owner;

  /// Groups every note by ownerId/moduleId, so the collection queries below
  /// look ids up instead of scanning `_boxes.notes.values`. `ownerId` is
  /// included because an owner's view also includes ownerless (pre-account)
  /// content - see [OwnerContext.isOwnedBy].
  late final RecordIndex<Note> _index = RecordIndex<Note>(() => _boxes.notes, idOf: (n) => n.id);
  late final GroupIndex<Note, String?> _byOwner = _index.groupBy((n) => n.ownerId);
  late final GroupIndex<Note, String> _byModule = _index.groupBy((n) => n.moduleId);

  Set<String> _ownedNoteIds(String owner) => {..._byOwner.idsFor(owner), ..._byOwner.idsFor(null)};

  List<Note> _resolveNotes(Iterable<String> ids) =>
      [for (final id in ids) if (_index.byId(id) != null) _index.byId(id) as Note];

  Result<String> _requireOwnerId() {
    final id = _owner.ownerId;
    if (id == null) {
      const message = 'No active session: cannot read module/note data without a signed-in account.';
      return Err(RepositoryError(message, cause: StateError(message)));
    }
    return Ok(id);
  }

  /// True if [moduleId] names a module that exists and is visible to the
  /// active owner. A small standalone lookup rather than depending on
  /// [ModuleRepository] directly, so the two repositories don't need each
  /// other at construction time (`ModuleRepository` depends on this one,
  /// for cascade-deleting a module's notes).
  bool _moduleExists(String moduleId) {
    final direct = _boxes.modules.get(moduleId);
    if (direct != null && direct.id == moduleId) {
      return _owner.isOwnedBy(direct.ownerId);
    }
    for (final m in _boxes.modules.values) {
      if (m.id == moduleId && _owner.isOwnedBy(m.ownerId)) return true;
    }
    return false;
  }

  /// Rejects [moduleId] if it doesn't name a module that exists (and is
  /// visible to the active owner) - so a note write can never create one
  /// that's unreachable from every module's tree.
  RepositoryError? _checkModuleId(String moduleId) {
    if (!_moduleExists(moduleId)) {
      final message = 'no such module "$moduleId"';
      return RepositoryError(message, cause: ArgumentError.value(moduleId, 'moduleId', message));
    }
    return null;
  }

  Result<List<Note>> getAllNotes() => _requireOwnerId().when(
        ok: (owner) => Ok(_resolveNotes(_ownedNoteIds(owner))),
        err: Err.new,
      );

  Result<List<Note>> getNotesForModule(String moduleId) => _requireOwnerId().when(
        ok: (owner) =>
            Ok(_resolveNotes(_ownedNoteIds(owner).intersection(_byModule.idsFor(moduleId)))),
        err: Err.new,
      );

  Result<int> getNotesCountForModule(String moduleId) => _requireOwnerId().when(
        ok: (owner) => Ok(_ownedNoteIds(owner).intersection(_byModule.idsFor(moduleId)).length),
        err: Err.new,
      );

  Result<Note> addNote(
    String moduleId, {
    String title = 'Untitled note',
    String content = '',
    List<String>? tags,
    String? aiSource,
  }) {
    final moduleError = _checkModuleId(moduleId);
    if (moduleError != null) return Err(moduleError);

    return _requireOwnerId().when(
      ok: (owner) {
        final note = Note(
          id: generateId(),
          moduleId: moduleId,
          title: title,
          content: content,
          tags: tags,
          aiSource: aiSource,
          ownerId: owner,
        );
        _boxes.notes.put(note.id, note);
        _index.put(note.id, note);
        return Ok(note);
      },
      err: Err.new,
    );
  }

  Result<void> updateNote(
    Note note, {
    String? title,
    String? content,
    List<String>? tags,
    String? aiSource,
    String? moduleId,
  }) {
    if (moduleId != null) {
      final moduleError = _checkModuleId(moduleId);
      if (moduleError != null) return Err(moduleError);
    }
    note.update(title: title, content: content, tags: tags, aiSource: aiSource, moduleId: moduleId);
    _index.put(note.key, note);
    return const Ok(null);
  }

  Result<void> addAttachment(Note note, NoteAttachment attachment) {
    note.attachments.add(attachment);
    note.save();
    return const Ok(null);
  }

  /// Removes the attachment record and deletes its stored copy on disk -
  /// the two are kept in sync here so no caller can do one without the
  /// other and leak an orphaned file.
  Future<Result<void>> removeAttachment(Note note, String attachmentId) async {
    NoteAttachment? attachment;
    for (final a in note.attachments) {
      if (a.id == attachmentId) attachment = a;
    }
    if (attachment == null) return const Ok(null);
    note.attachments.removeWhere((a) => a.id == attachmentId);
    await note.save();
    await deleteAttachmentFile(attachment.storedPath);
    return const Ok(null);
  }

  /// [addNote] and a fresh import key the box by the note's own id, so the
  /// common case is a single keyed [Box.get] rather than a scan. A record
  /// written before that (still keyed by Hive's auto-increment index) falls
  /// back to the linear search below.
  Result<void> deleteNote(String noteId) => _requireOwnerId().when(
        ok: (owner) {
          _boxes.noteDrafts.delete(noteId);

          final direct = _boxes.notes.get(noteId);
          if (direct != null && direct.id == noteId) {
            if (_owner.isOwnedBy(direct.ownerId)) {
              final key = direct.key;
              direct.delete();
              _index.remove(key);
            }
            return const Ok(null);
          }

          for (final note in _boxes.notes.values) {
            if (note.id == noteId && _owner.isOwnedBy(note.ownerId)) {
              final key = note.key;
              note.delete();
              _index.remove(key);
              return const Ok(null);
            }
          }
          // Already deleted (e.g. a concurrent delete) - nothing to do.
          return const Ok(null);
        },
        err: Err.new,
      );

  /// All distinct tags across every note, with how many notes use each,
  /// sorted by popularity (most-used first).
  Result<List<MapEntry<String, int>>> getAllTagsWithCounts() => _requireOwnerId().when(
        ok: (owner) {
          final counts = <String, int>{};
          for (final note in _boxes.notes.values) {
            if (!_owner.isOwnedBy(note.ownerId)) continue;
            for (final tag in note.tags) {
              counts[tag] = (counts[tag] ?? 0) + 1;
            }
          }
          final entries = counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
          return Ok(entries);
        },
        err: Err.new,
      );

  Result<List<Note>> getNotesByTag(String tag) => _requireOwnerId().when(
        ok: (owner) => Ok(_boxes.notes.values
            .where((n) => _owner.isOwnedBy(n.ownerId) && n.tags.contains(tag))
            .toList()),
        err: Err.new,
      );

  // --- Note drafts ---
  //
  // A separate, untyped box (plain maps, no HiveObject) holding in-progress
  // edits for existing notes, keyed by note id. Written far more often than
  // the note editor's own 2s autosave, so it catches edits made just before
  // an unclean close (app/window killed outright, skipping the editor's
  // normal save-on-exit flow) that autosave hasn't committed yet. Cleared as
  // soon as a save or autosave makes the real Note match it again.

  Map<String, dynamic>? getDraft(String noteId) =>
      (_boxes.noteDrafts.get(noteId) as Map?)?.cast<String, dynamic>();

  Result<void> saveDraft(String noteId,
      {required String title, required String content, required List<String> tags}) {
    _boxes.noteDrafts.put(noteId, {'title': title, 'content': content, 'tags': tags});
    return const Ok(null);
  }

  Result<void> clearDraft(String noteId) {
    _boxes.noteDrafts.delete(noteId);
    return const Ok(null);
  }
}

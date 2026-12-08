import '../core/result.dart';
import '../models/activity_item.dart';
import 'hive_boxes.dart';
import 'owner_context.dart';

/// The dashboard's activity feed: recently changed notes and modules,
/// merged into one timeline. Its own small repository rather than bolted
/// onto [ModuleRepository]/[NoteRepository], since it genuinely spans both.
class ActivityRepository {
  ActivityRepository(this._boxes, this._owner);

  final HiveBoxes _boxes;
  final OwnerContext _owner;

  /// The most recently changed notes and modules, newest first. A note
  /// counts as activity from the moment it's created (its `updatedAt` is
  /// always set); a module counts only once it's actually been created or
  /// edited through `ModuleRepository.addModule`/`updateModule` - one
  /// saved before [Module.updatedAt] existed, and never touched since, has
  /// nothing to report and is left out rather than sorted in at the epoch.
  ///
  /// [moduleId] restricts to that module's own activity plus notes inside
  /// it; [tag] restricts to notes carrying that tag (modules have no tags,
  /// so a [tag] filter always excludes module activity); [after]/[before]
  /// bound the timestamp range (inclusive on both ends).
  Result<List<ActivityItem>> getRecentActivity({
    int limit = 20,
    String? moduleId,
    String? tag,
    DateTime? after,
    DateTime? before,
  }) {
    final owner = _owner.ownerId;
    if (owner == null) {
      const message = 'No active session: cannot read module/note data without a signed-in account.';
      return Err(RepositoryError(message, cause: StateError(message)));
    }

    bool inRange(DateTime t) =>
        (after == null || !t.isBefore(after)) && (before == null || !t.isAfter(before));

    final items = <ActivityItem>[
      for (final note in _boxes.notes.values)
        if (_owner.isOwnedBy(note.ownerId) &&
            (moduleId == null || note.moduleId == moduleId) &&
            (tag == null || note.tags.contains(tag)) &&
            inRange(note.updatedAt))
          ActivityItem(
            type: ActivityType.note,
            id: note.id,
            title: note.title,
            moduleId: note.moduleId,
            timestamp: note.updatedAt,
          ),
      for (final module in _boxes.modules.values)
        if (_owner.isOwnedBy(module.ownerId) &&
            module.updatedAt != null &&
            tag == null &&
            (moduleId == null || module.id == moduleId) &&
            inRange(module.updatedAt!))
          ActivityItem(
            type: ActivityType.module,
            id: module.id,
            title: module.title,
            moduleId: module.id,
            timestamp: module.updatedAt!,
          ),
    ];
    items.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return Ok(items.take(limit).toList());
  }
}

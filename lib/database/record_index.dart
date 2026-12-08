import 'dart:async';

import 'package:hive/hive.dart';

/// A secondary index over a box's current contents, grouping records by
/// keys derived from them ([GroupIndex]) so a collection query can look up
/// the ids of matching records instead of filtering every value in the box.
///
/// Indexed by each record's own [idOf] rather than the box key, since some
/// records are still keyed by Hive's old auto-increment index rather than
/// their own id (see the box-key fallback in `ModuleRepository.findModule`).
///
/// [put] and [remove] let a repository update the index synchronously right
/// after its own box write, so a read in the same call (no `await` between
/// them, as the existing tests rely on) sees it immediately. [Box.watch] is
/// also used as a backstop, so a write that bypasses the repository
/// entirely (`AccountRepository.claimOrphanedContent`, a backup restore)
/// still lands in the index - just after the write's own `async` function
/// yields, same as those callers already assume for anything else they
/// touch.
///
/// Takes a box *getter* rather than a fixed [Box] because the repositories
/// this backs are long-lived singletons ([Repositories]) while the box
/// underneath can be closed and reopened as a new instance (every test file
/// does this between tests, under the same box name) - [_ensureBuilt]
/// rebinds and rebuilds from scratch whenever that happens, rather than
/// going stale against a box nobody can read from any more.
class RecordIndex<T> {
  RecordIndex(this._boxOf, {required this.idOf});

  final Box<T> Function() _boxOf;
  final String Function(T value) idOf;

  Box<T>? _boundBox;
  final Map<String, T> _byId = {};
  final Map<dynamic, String> _idByBoxKey = {};
  final List<GroupIndex<T, dynamic>> _groups = [];
  StreamSubscription<BoxEvent>? _subscription;

  void _ensureBuilt() {
    final box = _boxOf();
    if (identical(box, _boundBox)) return;
    _rebind(box);
  }

  void _rebind(Box<T> box) {
    _subscription?.cancel();
    _byId.clear();
    _idByBoxKey.clear();
    for (final group in _groups) {
      group._idsByKey.clear();
    }
    _boundBox = box;
    for (final entry in box.toMap().entries) {
      _apply(entry.key, entry.value);
    }
    _subscription = box.watch().listen((event) {
      if (event.deleted) {
        _applyDelete(event.key);
      } else {
        _apply(event.key, event.value as T);
      }
    });
  }

  void _apply(dynamic boxKey, T value) {
    final id = idOf(value);
    final oldId = _idByBoxKey[boxKey];
    final old = oldId == null ? null : _byId[oldId];
    if (oldId != null && oldId != id) _byId.remove(oldId);
    _idByBoxKey[boxKey] = id;
    _byId[id] = value;
    for (final group in _groups) {
      group._update(id, old, value);
    }
  }

  void _applyDelete(dynamic boxKey) {
    final id = _idByBoxKey.remove(boxKey);
    if (id == null) return;
    final old = _byId.remove(id);
    for (final group in _groups) {
      group._update(id, old, null);
    }
  }

  /// Call right after writing [value] to the box under [boxKey] (the same
  /// key passed to [Box.put], or the object's own `.key` after `.save()`),
  /// so every [GroupIndex] built from this one reflects it immediately.
  void put(dynamic boxKey, T value) {
    _ensureBuilt();
    _apply(boxKey, value);
  }

  /// Call right after deleting the record stored under [boxKey] (the
  /// object's own `.key`, read before calling `.delete()`).
  void remove(dynamic boxKey) {
    _ensureBuilt();
    _applyDelete(boxKey);
  }

  /// The record with this model id, or null if it isn't in the box (or
  /// isn't visible - callers still apply their own ownership filter).
  T? byId(String id) {
    _ensureBuilt();
    return _byId[id];
  }

  /// A live grouping of this index's records by [keyOf], kept in sync as
  /// the box changes. Call once and keep the result - each call re-scans
  /// the box's current contents to seed it.
  GroupIndex<T, K> groupBy<K>(K Function(T value) keyOf) {
    _ensureBuilt();
    final group = GroupIndex<T, K>._(keyOf, this);
    for (final value in _byId.values) {
      group._add(idOf(value), keyOf(value));
    }
    _groups.add(group);
    return group;
  }
}

/// One [RecordIndex] grouped by a key - e.g. modules by `ownerId`, or notes
/// by `moduleId`. [idsFor] is the keyed lookup that replaces a `box.values
/// .where(...)` scan.
class GroupIndex<T, K> {
  GroupIndex._(this._keyOf, this._records);

  final K Function(T value) _keyOf;
  final RecordIndex<T> _records;
  final Map<K, Set<String>> _idsByKey = {};

  void _update(String id, T? old, T? value) {
    if (old != null) _remove(id, _keyOf(old));
    if (value != null) _add(id, _keyOf(value));
  }

  void _add(String id, K key) => (_idsByKey[key] ??= <String>{}).add(id);

  void _remove(String id, K key) {
    final ids = _idsByKey[key];
    ids?.remove(id);
    if (ids != null && ids.isEmpty) _idsByKey.remove(key);
  }

  /// The ids of every record whose [_keyOf] equals [key].
  Set<String> idsFor(K key) {
    _records._ensureBuilt();
    return _idsByKey[key] ?? const <String>{};
  }

  /// The records themselves, resolved through [RecordIndex.byId].
  List<T> operator [](K key) =>
      [for (final id in idsFor(key)) if (_records.byId(id) != null) _records.byId(id) as T];
}

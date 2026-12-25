import 'models.dart';

/// Persistence boundary implemented by Drift/SQLite in Flutter
/// or by [InMemorySyncStorage] in fast deterministic unit tests.
abstract class LocalSyncStorage {
  Future<SyncItem?> getItem(String id);
  Future<List<SyncItem>> listItems({bool includeDeleted = false});
  Future<void> putItem(SyncItem item);

  Future<List<PendingMutation>> getPendingMutations();
  Future<void> enqueueMutation(PendingMutation mutation);
  Future<void> updateMutation(PendingMutation mutation);
  Future<void> removeMutation(String mutationId);

  Future<void> recordConflict(ConflictRecord conflict);
  Future<List<ConflictRecord>> getConflicts();

  Future<int> getCursor();
  Future<void> setCursor(int cursor);
}

class InMemorySyncStorage implements LocalSyncStorage {
  final Map<String, SyncItem> _items = {};
  final List<PendingMutation> _queue = [];
  final List<ConflictRecord> _conflicts = [];
  int _cursor = 0;

  @override
  Future<SyncItem?> getItem(String id) async => _items[id];

  @override
  Future<List<SyncItem>> listItems({bool includeDeleted = false}) async {
    return _items.values
        .where((item) => includeDeleted || !item.deleted)
        .toList(growable: false);
  }

  @override
  Future<void> putItem(SyncItem item) async {
    _items[item.id] = item;
  }

  @override
  Future<List<PendingMutation>> getPendingMutations() async =>
      List<PendingMutation>.unmodifiable(_queue);

  @override
  Future<void> enqueueMutation(PendingMutation mutation) async {
    _queue.add(mutation);
  }

  @override
  Future<void> updateMutation(PendingMutation mutation) async {
    final idx = _queue.indexWhere((m) => m.mutationId == mutation.mutationId);
    if (idx != -1) {
      _queue[idx] = mutation;
    }
  }

  @override
  Future<void> removeMutation(String mutationId) async {
    _queue.removeWhere((m) => m.mutationId == mutationId);
  }

  @override
  Future<void> recordConflict(ConflictRecord conflict) async {
    _conflicts.add(conflict);
  }

  @override
  Future<List<ConflictRecord>> getConflicts() async =>
      List<ConflictRecord>.unmodifiable(_conflicts);

  @override
  Future<int> getCursor() async => _cursor;

  @override
  Future<void> setCursor(int cursor) async {
    _cursor = cursor;
  }
}

import 'package:sync_core/sync_core.dart';
import 'package:test/test.dart';

class FakeTransport implements SyncTransport {
  bool failNextPush = false;
  final List<List<PendingMutation>> pushedBatches = [];
  final Map<String, PushResultItem> _processed = {};
  final Map<String, SyncItem> _serverItems = {};
  int _seq = 0;

  void seedServerItem(SyncItem item) {
    _serverItems[item.id] = item;
    if (item.seq > _seq) _seq = item.seq;
  }

  @override
  Future<List<PushResultItem>> push(List<PendingMutation> mutations) async {
    pushedBatches.add(List<PendingMutation>.of(mutations));
    if (failNextPush) {
      failNextPush = false;
      throw SyncNetworkException('simulated offline drop');
    }

    final results = <PushResultItem>[];
    for (final m in mutations) {
      final prev = _processed[m.mutationId];
      if (prev != null) {
        results.add(PushResultItem(
          mutationId: m.mutationId,
          itemId: m.itemId,
          outcome: PushOutcome.duplicate,
          reason: 'already processed',
          serverItem: prev.serverItem,
        ));
        continue;
      }

      final existing = _serverItems[m.itemId];
      if (existing != null && existing.version != m.clientVersion) {
        final conflict = PushResultItem(
          mutationId: m.mutationId,
          itemId: m.itemId,
          outcome: PushOutcome.conflict,
          reason: 'version mismatch',
          serverItem: existing,
        );
        _processed[m.mutationId] = conflict;
        results.add(conflict);
        continue;
      }

      _seq += 1;
      final saved = SyncItem(
        id: m.itemId,
        title: m.operation == MutationOperation.delete ? (existing?.title ?? '') : (m.title ?? ''),
        status: m.status ?? existing?.status ?? 'open',
        version: (existing?.version ?? 0) + 1,
        seq: _seq,
        updatedAt: DateTime.utc(2026, 12, 25, 12, 0, _seq),
        deleted: m.operation == MutationOperation.delete,
      );
      _serverItems[m.itemId] = saved;
      final applied = PushResultItem(
        mutationId: m.mutationId,
        itemId: m.itemId,
        outcome: PushOutcome.applied,
        serverItem: saved,
      );
      _processed[m.mutationId] = applied;
      results.add(applied);
    }
    return results;
  }

  @override
  Future<PullResult> pull({required int since, int limit = 100}) async {
    final delta = _serverItems.values
        .where((i) => i.seq > since)
        .toList()
      ..sort((a, b) => a.seq.compareTo(b.seq));
    final page = delta.take(limit).toList();
    final nextCursor = page.isEmpty ? since : page.last.seq;
    return PullResult(
      items: page,
      nextCursor: nextCursor,
      hasMore: delta.length > limit,
    );
  }
}

void main() {
  test('preserves mutationId across network retry and applies cleanly once back online', () async {
    var currentTime = DateTime.utc(2026, 12, 25, 10, 0, 0);
    var counter = 0;
    final storage = InMemorySyncStorage();
    final transport = FakeTransport()..failNextPush = true;

    final engine = OfflineSyncEngine(
      storage: storage,
      transport: transport,
      idGenerator: () => 'mut-fixed-${++counter}',
      clock: () => currentTime,
      baseBackoff: const Duration(seconds: 2),
    );

    await engine.enqueueUpsert(itemId: 'task-1', title: 'Offline created task');

    // First attempt fails -> queued mutation stays with retryCount=1 and backoff scheduled.
    final first = await engine.syncOnce();
    expect(first.networkFailed, isTrue);
    final pendingAfterFail = await storage.getPendingMutations();
    expect(pendingAfterFail, hasLength(1));
    expect(pendingAfterFail.first.mutationId, 'mut-fixed-1');
    expect(pendingAfterFail.first.retryCount, 1);

    // Calling immediately before backoff expires does not hit network.
    final skipped = await engine.syncOnce();
    expect(skipped.applied, 0);
    expect(transport.pushedBatches, hasLength(1));

    // Advance past backoff window -> retries with EXACT SAME mutationId.
    currentTime = currentTime.add(const Duration(seconds: 3));
    final second = await engine.syncOnce();
    expect(second.networkFailed, isFalse);
    expect(second.applied, 1);
    expect(transport.pushedBatches[1].first.mutationId, 'mut-fixed-1');
    expect(await storage.getPendingMutations(), isEmpty);

    final stored = await storage.getItem('task-1');
    expect(stored?.version, 1);
    expect(second.cursor, 1);
  });

  test('surfaces optimistic concurrency conflict and keeps authoritative server state', () async {
    final storage = InMemorySyncStorage();
    final transport = FakeTransport();

    // Server already has version 2 from another device.
    transport.seedServerItem(SyncItem(
      id: 'task-9',
      title: 'Server authoritative edit',
      status: 'done',
      version: 2,
      seq: 5,
      updatedAt: DateTime.utc(2026, 12, 25, 11, 0, 0),
    ));

    // Local device still has stale version 1.
    await storage.putItem(SyncItem(
      id: 'task-9',
      title: 'Local outdated copy',
      status: 'open',
      version: 1,
      seq: 3,
      updatedAt: DateTime.utc(2026, 12, 25, 10, 0, 0),
    ));

    final engine = OfflineSyncEngine(
      storage: storage,
      transport: transport,
      clock: () => DateTime.utc(2026, 12, 25, 11, 5, 0),
    );

    await engine.enqueueUpsert(itemId: 'task-9', title: 'Offline conflicting edit');
    final summary = await engine.syncOnce();

    expect(summary.conflicts, hasLength(1));
    expect(summary.conflicts.first.serverItem?.title, 'Server authoritative edit');
    expect((await storage.getConflicts()), hasLength(1));
    expect((await storage.getItem('task-9'))?.version, 2);
    expect(await storage.getPendingMutations(), isEmpty);
  });

  test('pulls remote deltas and advances monotonic cursor', () async {
    final storage = InMemorySyncStorage();
    final transport = FakeTransport();

    transport.seedServerItem(SyncItem(
      id: 'remote-1',
      title: 'Remote item A',
      status: 'open',
      version: 1,
      seq: 1,
      updatedAt: DateTime.utc(2026, 12, 25, 12, 0, 0),
    ));
    transport.seedServerItem(SyncItem(
      id: 'remote-2',
      title: 'Remote item B',
      status: 'done',
      version: 1,
      seq: 2,
      updatedAt: DateTime.utc(2026, 12, 25, 12, 1, 0),
    ));

    final engine = OfflineSyncEngine(storage: storage, transport: transport);
    final summary = await engine.syncOnce();

    expect(summary.pulled, 2);
    expect(summary.cursor, 2);
    expect(await storage.getCursor(), 2);
    expect((await storage.listItems()).map((e) => e.id).toSet(), {'remote-1', 'remote-2'});
  });
}

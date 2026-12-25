import 'dart:math';

import 'models.dart';
import 'storage.dart';
import 'transport.dart';

/// Offline-first sync engine with idempotent retries, capped exponential backoff,
/// optimistic conflict surfacing, and monotonic cursor delta pulls.
class OfflineSyncEngine {
  OfflineSyncEngine({
    required this.storage,
    required this.transport,
    this.idGenerator,
    DateTime Function()? clock,
    this.baseBackoff = const Duration(seconds: 2),
    this.maxBackoff = const Duration(minutes: 5),
  }) : _clock = clock ?? DateTime.now;

  final LocalSyncStorage storage;
  final SyncTransport transport;
  final String Function()? idGenerator;
  final DateTime Function() _clock;
  final Duration baseBackoff;
  final Duration maxBackoff;

  int _seqCounter = 0;

  String _nextMutationId() {
    if (idGenerator != null) {
      return idGenerator!();
    }
    _seqCounter += 1;
    final micros = _clock().toUtc().microsecondsSinceEpoch;
    return 'mut-$micros-$_seqCounter';
  }

  Future<SyncItem> enqueueUpsert({
    required String itemId,
    required String title,
    String status = 'open',
  }) async {
    final now = _clock().toUtc();
    final existing = await storage.getItem(itemId);
    final baseVersion = existing?.version ?? 0;

    final local = SyncItem(
      id: itemId,
      title: title,
      status: status,
      version: baseVersion,
      seq: existing?.seq ?? 0,
      updatedAt: now,
      deleted: false,
    );
    await storage.putItem(local);

    final mutation = PendingMutation(
      mutationId: _nextMutationId(),
      itemId: itemId,
      operation: MutationOperation.upsert,
      clientVersion: baseVersion,
      title: title,
      status: status,
      createdAt: now,
    );
    await storage.enqueueMutation(mutation);
    return local;
  }

  Future<void> enqueueDelete({required String itemId}) async {
    final existing = await storage.getItem(itemId);
    if (existing == null) return;

    final now = _clock().toUtc();
    await storage.putItem(existing.copyWith(deleted: true, updatedAt: now));
    await storage.enqueueMutation(
      PendingMutation(
        mutationId: _nextMutationId(),
        itemId: itemId,
        operation: MutationOperation.delete,
        clientVersion: existing.version,
        createdAt: now,
      ),
    );
  }

  Future<SyncSummary> syncOnce() async {
    final now = _clock().toUtc();
    final allPending = await storage.getPendingMutations();
    final due = allPending
        .where((m) => m.nextAttemptAt == null || !m.nextAttemptAt!.isAfter(now))
        .toList(growable: false);

    var applied = 0;
    var duplicates = 0;
    final conflicts = <ConflictRecord>[];
    var networkFailed = false;

    if (due.isNotEmpty) {
      try {
        final results = await transport.push(due);
        final byId = {for (final m in due) m.mutationId: m};

        for (final res in results) {
          final original = byId[res.mutationId];
          if (original == null) continue;

          switch (res.outcome) {
            case PushOutcome.applied:
              applied += 1;
              if (res.serverItem != null) {
                await storage.putItem(res.serverItem!);
              }
              await storage.removeMutation(res.mutationId);
            case PushOutcome.duplicate:
              duplicates += 1;
              if (res.serverItem != null) {
                await storage.putItem(res.serverItem!);
              }
              await storage.removeMutation(res.mutationId);
            case PushOutcome.conflict:
              final record = ConflictRecord(
                mutation: original,
                reason: res.reason ?? 'server version conflict',
                serverItem: res.serverItem,
              );
              conflicts.add(record);
              await storage.recordConflict(record);
              if (res.serverItem != null) {
                await storage.putItem(res.serverItem!);
              }
              await storage.removeMutation(res.mutationId);
          }
        }
      } on SyncNetworkException {
        networkFailed = true;
        for (final m in due) {
          final nextRetry = m.retryCount + 1;
          final delay = _computeBackoff(nextRetry);
          // Preserve the exact same mutationId so retries remain idempotent.
          await storage.updateMutation(
            m.scheduleRetry(
              newRetryCount: nextRetry,
              nextAttempt: now.add(delay),
            ),
          );
        }
      }
    }

    var pulled = 0;
    var cursor = await storage.getCursor();
    if (!networkFailed) {
      try {
        var hasMore = true;
        while (hasMore) {
          final page = await transport.pull(since: cursor);
          for (final item in page.items) {
            await storage.putItem(item);
            pulled += 1;
          }
          if (page.nextCursor > cursor) {
            cursor = page.nextCursor;
            await storage.setCursor(cursor);
          }
          hasMore = page.hasMore && page.items.isNotEmpty;
        }
      } on SyncNetworkException {
        networkFailed = true;
      }
    }

    return SyncSummary(
      applied: applied,
      duplicates: duplicates,
      conflicts: conflicts,
      pulled: pulled,
      cursor: cursor,
      networkFailed: networkFailed,
    );
  }

  Duration _computeBackoff(int retryCount) {
    final exponent = min(retryCount - 1, 10);
    final rawMs = baseBackoff.inMilliseconds * (1 << exponent);
    final cappedMs = min(rawMs, maxBackoff.inMilliseconds);
    return Duration(milliseconds: cappedMs);
  }
}

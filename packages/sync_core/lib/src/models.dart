enum MutationOperation { upsert, delete }

enum PushOutcome { applied, duplicate, conflict }

class SyncItem {
  const SyncItem({
    required this.id,
    required this.title,
    required this.status,
    required this.version,
    required this.seq,
    required this.updatedAt,
    this.deleted = false,
  });

  final String id;
  final String title;
  final String status;
  final int version;
  final int seq;
  final DateTime updatedAt;
  final bool deleted;

  SyncItem copyWith({
    String? title,
    String? status,
    int? version,
    int? seq,
    DateTime? updatedAt,
    bool? deleted,
  }) {
    return SyncItem(
      id: id,
      title: title ?? this.title,
      status: status ?? this.status,
      version: version ?? this.version,
      seq: seq ?? this.seq,
      updatedAt: updatedAt ?? this.updatedAt,
      deleted: deleted ?? this.deleted,
    );
  }

  factory SyncItem.fromJson(Map<String, dynamic> json) {
    return SyncItem(
      id: json['id'] as String,
      title: (json['title'] as String?) ?? '',
      status: (json['status'] as String?) ?? 'open',
      version: (json['version'] as num?)?.toInt() ?? 0,
      seq: (json['seq'] as num?)?.toInt() ?? 0,
      updatedAt: DateTime.tryParse((json['updated_at'] as String?) ?? '')?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      deleted: (json['deleted'] as bool?) ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'status': status,
        'version': version,
        'seq': seq,
        'updated_at': updatedAt.toUtc().toIso8601String(),
        'deleted': deleted,
      };
}

class PendingMutation {
  const PendingMutation({
    required this.mutationId,
    required this.itemId,
    required this.operation,
    required this.clientVersion,
    required this.createdAt,
    this.title,
    this.status,
    this.retryCount = 0,
    this.nextAttemptAt,
  });

  /// Stable idempotency key preserved across network retries.
  final String mutationId;
  final String itemId;
  final MutationOperation operation;
  final int clientVersion;
  final String? title;
  final String? status;
  final DateTime createdAt;
  final int retryCount;
  final DateTime? nextAttemptAt;

  PendingMutation scheduleRetry({
    required int newRetryCount,
    required DateTime nextAttempt,
  }) {
    return PendingMutation(
      mutationId: mutationId,
      itemId: itemId,
      operation: operation,
      clientVersion: clientVersion,
      title: title,
      status: status,
      createdAt: createdAt,
      retryCount: newRetryCount,
      nextAttemptAt: nextAttempt,
    );
  }

  Map<String, dynamic> toPushJson() => {
        'mutation_id': mutationId,
        'item_id': itemId,
        'operation': operation.name,
        'client_version': clientVersion,
        if (title != null) 'title': title,
        if (status != null) 'status': status,
      };
}

class PushResultItem {
  const PushResultItem({
    required this.mutationId,
    required this.itemId,
    required this.outcome,
    this.reason,
    this.serverItem,
  });

  final String mutationId;
  final String itemId;
  final PushOutcome outcome;
  final String? reason;
  final SyncItem? serverItem;
}

class ConflictRecord {
  const ConflictRecord({
    required this.mutation,
    required this.reason,
    this.serverItem,
  });

  final PendingMutation mutation;
  final String reason;
  final SyncItem? serverItem;
}

class PullResult {
  const PullResult({
    required this.items,
    required this.nextCursor,
    required this.hasMore,
  });

  final List<SyncItem> items;
  final int nextCursor;
  final bool hasMore;
}

class SyncSummary {
  const SyncSummary({
    required this.applied,
    required this.duplicates,
    required this.conflicts,
    required this.pulled,
    required this.cursor,
    this.networkFailed = false,
  });

  final int applied;
  final int duplicates;
  final List<ConflictRecord> conflicts;
  final int pulled;
  final int cursor;
  final bool networkFailed;
}

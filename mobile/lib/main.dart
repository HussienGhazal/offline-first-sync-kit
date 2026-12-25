import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:sync_core/sync_core.dart';

import 'data/drift_sync_storage.dart';
import 'presentation/sync_cubit.dart';

void main() {
  final storage = DriftAdapterBlueprint();
  final engine = OfflineSyncEngine(
    storage: storage,
    transport: _UnconfiguredTransport(),
  );
  runApp(
    BlocProvider(
      create: (_) => SyncCubit(engine),
      child: const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text('Offline-First Sync Kit (see packages/sync_core & backend)'),
          ),
        ),
      ),
    ),
  );
}

class _UnconfiguredTransport implements SyncTransport {
  @override
  Future<PullResult> pull({required int since, int limit = 100}) async =>
      PullResult(items: const [], nextCursor: since, hasMore: false);

  @override
  Future<List<PushResultItem>> push(List<PendingMutation> mutations) async =>
      throw SyncNetworkException('Configure backend base URL before syncing.');
}

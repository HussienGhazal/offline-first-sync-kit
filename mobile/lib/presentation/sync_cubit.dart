import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:sync_core/sync_core.dart';

class SyncViewState {
  const SyncViewState({
    this.items = const [],
    this.conflicts = const [],
    this.syncing = false,
    this.offline = false,
    this.cursor = 0,
  });

  final List<SyncItem> items;
  final List<ConflictRecord> conflicts;
  final bool syncing;
  final bool offline;
  final int cursor;

  SyncViewState copyWith({
    List<SyncItem>? items,
    List<ConflictRecord>? conflicts,
    bool? syncing,
    bool? offline,
    int? cursor,
  }) {
    return SyncViewState(
      items: items ?? this.items,
      conflicts: conflicts ?? this.conflicts,
      syncing: syncing ?? this.syncing,
      offline: offline ?? this.offline,
      cursor: cursor ?? this.cursor,
    );
  }
}

class SyncCubit extends Cubit<SyncViewState> {
  SyncCubit(this._engine) : super(const SyncViewState());

  final OfflineSyncEngine _engine;

  Future<void> addTask(String itemId, String title) async {
    await _engine.enqueueUpsert(itemId: itemId, title: title);
    final items = await _engine.storage.listItems();
    emit(state.copyWith(items: items));
  }

  Future<void> syncNow() async {
    emit(state.copyWith(syncing: true));
    final summary = await _engine.syncOnce();
    final items = await _engine.storage.listItems();
    final conflicts = await _engine.storage.getConflicts();
    emit(state.copyWith(
      items: items,
      conflicts: conflicts,
      syncing: false,
      offline: summary.networkFailed,
      cursor: summary.cursor,
    ));
  }
}

/// Reference adapter boundary showing how Drift (SQLite) plugs into
/// `LocalSyncStorage` from `packages/sync_core` inside a Flutter app.
///
/// In a production Flutter app, replace the backing maps with Drift table
/// classes (`SyncItemsTable`, `PendingMutationsTable`, `SyncMetaTable`) so
/// queued mutations and the monotonic cursor survive app restarts.
///
/// Keeping `sync_core` free of Flutter and SQLite imports lets the full sync
/// state machine run under fast `dart test` CI without device emulators.
library;

import 'package:sync_core/sync_core.dart';

class DriftAdapterBlueprint extends InMemorySyncStorage {}

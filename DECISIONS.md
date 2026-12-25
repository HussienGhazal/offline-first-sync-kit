# Engineering Decisions (`DECISIONS.md`)

Short rationale for the main design choices in `offline-first-sync-kit`.

## ADR-1: Client-Generated Idempotency Keys (`mutation_id`)

- **Problem:** On unstable mobile networks, a server may commit a `POST /sync/push` request while the HTTP response drops. Blind retries create duplicate records or false version conflicts.
- **Decision:** Every `PendingMutation` gets a stable `mutation_id` generated at enqueue time and preserved unchanged across retries. The backend stores processed IDs in an idempotency ledger and responds with `outcome: "duplicate"` on replay.
- **Trade-off:** Requires storing processed mutation IDs (with TTL/pruning in production SQL databases).

## ADR-2: Optimistic Concurrency Control Over Blind Last-Write-Wins (LWW)

- **Problem:** Silent LWW overwrites other users' changes and relies on device clocks that are frequently skewed on field devices.
- **Decision:** Each item carries an integer `version` incremented strictly by the server. A push whose `client_version` does not match the current server `version` returns `outcome: "conflict"` alongside the authoritative `server_item`. The client records the conflict for inspection instead of silently discarding data.
- **Trade-off:** Adds explicit conflict state to the UI, which is essential for ledgers, orders, and field records.

## ADR-3: Monotonic Sequence Cursors (`seq`) Instead of `updated_at` Timestamps

- **Problem:** Timestamp-based delta pulls miss records created within the same millisecond or affected by clock drift across nodes.
- **Decision:** Every committed write increments a server-side monotonic integer `seq`. Clients pass `?since=<cursor>` and persist `next_cursor` after each pull page.
- **Trade-off:** Multi-region active-active setups need a centralized sequence/LOG or Lamport/HLC strategy; a single-writer backend keeps `seq` trivial and exact.

## ADR-4: Isolate `sync_core` as Pure Dart & Go Backend with Stdlib Only

- **Problem:** Coupling sync queue logic directly to Flutter widgets or SQLite drivers forces slow emulator runs for unit tests. Heavy Go frameworks hide simple HTTP/auth mechanics.
- **Decision:** Keep the entire sync state machine in `packages/sync_core` (zero Flutter imports) tested via fast `dart test`, and keep the Go backend on stdlib (`net/http` Go 1.22 routing, `crypto/hmac` constant-time HS256 verification, `log/slog`, `sync.RWMutex`) behind the `SyncStore` interface.
- **Trade-off:** `mobile/lib/data/drift_sync_storage.dart` serves as the wiring blueprint for Drift/SQLite; swapping `MemoryStore` for PostgreSQL only touches `backend/internal/store/`.

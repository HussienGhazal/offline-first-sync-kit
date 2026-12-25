# offline-first-sync-kit

A compact, runnable reference architecture for offline-first mobile synchronization across **Go (`net/http`)**, **Pure Dart (`sync_core`)**, and **Flutter (`BLoC/Cubit`)** — built for unstable network environments.

Built by **Hussien Ghazal** ([Aalij.dev](https://aalij.dev)).

## Architecture

```text
Flutter UI (mobile/) ──▶ SyncCubit (BLoC/Cubit)
                              │
                              ▼
                  packages/sync_core (Pure Dart)
                  • LocalSyncStorage (Drift/SQLite boundary)
                  • PendingMutation queue (stable mutationId)
                  • Capped exponential backoff on network drop
                  • Optimistic conflict surfacing
                  • Monotonic cursor delta pull
                              │
                       HTTPS + Bearer JWT
                              ▼
                  backend/ (Go 1.22 stdlib)
                  • POST /api/v1/auth/token   (demo token issuer)
                  • POST /api/v1/sync/push    (idempotency ledger + version check)
                  • GET  /api/v1/sync/pull    (monotonic `seq` cursor delta feed)
                  • GET  /healthz
```

## Quick Start (under 2 minutes)

```bash
docker compose up --build -d
curl -s http://127.0.0.1:8080/healthz
```

### Demo Sync Flow

```bash
# 1. Request a demo JWT
TOKEN=$(curl -s -X POST http://127.0.0.1:8080/api/v1/auth/token \
  -H 'Content-Type: application/json' \
  -d '{"device_id":"tablet-1"}' | jq -r .token)

# 2. Push an idempotent mutation
curl -s -X POST http://127.0.0.1:8080/api/v1/sync/push \
  -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{"mutations":[{"mutation_id":"m-1","item_id":"task-1","operation":"upsert","client_version":0,"title":"Deliver order","status":"open"}]}'

# 3. Retry the exact same mutation_id -> returns "duplicate" (no double write)
# 4. Pull deltas from cursor 0
curl -s "http://127.0.0.1:8080/api/v1/sync/pull?since=0&limit=50" \
  -H "Authorization: Bearer $TOKEN"
```

## Running Tests

### Go Backend (race detector enabled)

```bash
cd backend && go test -race -v ./...
```

### Pure Dart Sync Engine

```bash
cd packages/sync_core && dart pub get && dart test
```

## Scope Caveats

- `MemoryStore` persists state atomically to a JSON snapshot file when `DATA_FILE` is set. For multi-instance production backends, implement the `SyncStore` interface with PostgreSQL (`INSERT ... ON CONFLICT` for idempotency and transactional version checks).
- `POST /api/v1/auth/token` is a local demo token issuer; replace it with real user/device authentication in production.
- `mobile/` is a minimal `BLoC/Cubit` wiring sample showing how Drift/SQLite attaches to `LocalSyncStorage` from `packages/sync_core`.

## Design Trade-Offs

See [DECISIONS.md](./DECISIONS.md) for the short engineering decision log.

## License

MIT — © 2026 Hussien Ghazal

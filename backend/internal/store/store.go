package store

import "github.com/HussienGhazal/offline-first-sync-kit/backend/internal/domain"

// SyncStore abstracts mutation application, idempotency tracking, and delta pull.
// Implementations can swap the in-memory/JSON store for PostgreSQL or SQLite
// without changing the HTTP transport layer.
type SyncStore interface {
	ApplyBatch(mutations []domain.Mutation) (domain.PushResponse, error)
	PullSince(cursor int64, limit int) (domain.PullResponse, error)
}

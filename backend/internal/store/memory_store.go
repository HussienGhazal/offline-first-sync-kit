package store

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"sync"
	"time"

	"github.com/HussienGhazal/offline-first-sync-kit/backend/internal/domain"
)

type snapshot struct {
	Seq     int64                       `json:"seq"`
	Items   map[string]domain.TaskItem  `json:"items"`
	Applied map[string]domain.PushResult `json:"applied"`
}

// MemoryStore is a concurrency-safe SyncStore with optional atomic JSON snapshot persistence.
// It uses a monotonic sequence counter for delta pulls (immune to client clock skew),
// an idempotency ledger keyed by mutation_id, and optimistic concurrency checks via version.
type MemoryStore struct {
	mu       sync.RWMutex
	seq      int64
	items    map[string]domain.TaskItem
	applied  map[string]domain.PushResult
	dataFile string
	now      func() time.Time
}

func NewMemoryStore(dataFile string) (*MemoryStore, error) {
	s := &MemoryStore{
		items:    make(map[string]domain.TaskItem),
		applied:  make(map[string]domain.PushResult),
		dataFile: dataFile,
		now:      time.Now,
	}
	if dataFile != "" {
		if err := s.load(); err != nil {
			return nil, err
		}
	}
	return s, nil
}

func (s *MemoryStore) WithClock(now func() time.Time) *MemoryStore {
	s.now = now
	return s
}

func (s *MemoryStore) ApplyBatch(mutations []domain.Mutation) (domain.PushResponse, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	results := make([]domain.PushResult, 0, len(mutations))
	changed := false

	for _, m := range mutations {
		if m.MutationID == "" || m.ItemID == "" {
			results = append(results, domain.PushResult{
				MutationID: m.MutationID,
				ItemID:     m.ItemID,
				Outcome:    domain.StatusConflict,
				Reason:     "mutation_id and item_id are required",
			})
			continue
		}

		// Idempotency check: retries carrying an already-processed mutation_id
		// return a duplicate acknowledgement without re-applying state.
		if prev, seen := s.applied[m.MutationID]; seen {
			dup := prev
			dup.Outcome = domain.StatusDuplicate
			dup.Reason = "mutation_id already processed"
			results = append(results, dup)
			continue
		}

		if m.Operation != domain.OpUpsert && m.Operation != domain.OpDelete {
			results = append(results, domain.PushResult{
				MutationID: m.MutationID,
				ItemID:     m.ItemID,
				Outcome:    domain.StatusConflict,
				Reason:     fmt.Sprintf("unsupported operation %q", m.Operation),
			})
			continue
		}

		existing, exists := s.items[m.ItemID]
		// Optimistic concurrency check: client must base edits on the current server version.
		if exists && m.ClientVersion != existing.Version {
			copyItem := existing
			res := domain.PushResult{
				MutationID: m.MutationID,
				ItemID:     m.ItemID,
				Outcome:    domain.StatusConflict,
				Reason:     fmt.Sprintf("version mismatch: client=%d server=%d", m.ClientVersion, existing.Version),
				ServerItem: &copyItem,
			}
			s.applied[m.MutationID] = res
			results = append(results, res)
			changed = true
			continue
		}
		if !exists && m.ClientVersion != 0 {
			res := domain.PushResult{
				MutationID: m.MutationID,
				ItemID:     m.ItemID,
				Outcome:    domain.StatusConflict,
				Reason:     fmt.Sprintf("item missing on server for client_version=%d", m.ClientVersion),
			}
			s.applied[m.MutationID] = res
			results = append(results, res)
			changed = true
			continue
		}

		s.seq++
		nextVersion := int64(1)
		if exists {
			nextVersion = existing.Version + 1
		}

		item := domain.TaskItem{
			ID:        m.ItemID,
			Title:     m.Title,
			Status:    m.Status,
			Version:   nextVersion,
			Seq:       s.seq,
			UpdatedAt: s.now().UTC(),
			Deleted:   m.Operation == domain.OpDelete,
		}
		if item.Deleted {
			item.Title = existing.Title
			item.Status = existing.Status
		} else if item.Status == "" {
			item.Status = "open"
		}

		s.items[m.ItemID] = item
		copyItem := item
		res := domain.PushResult{
			MutationID: m.MutationID,
			ItemID:     m.ItemID,
			Outcome:    domain.StatusApplied,
			ServerItem: &copyItem,
		}
		s.applied[m.MutationID] = res
		results = append(results, res)
		changed = true
	}

	if changed && s.dataFile != "" {
		if err := s.saveLocked(); err != nil {
			return domain.PushResponse{}, err
		}
	}

	return domain.PushResponse{
		Results: results,
		Cursor:  s.seq,
	}, nil
}

func (s *MemoryStore) PullSince(cursor int64, limit int) (domain.PullResponse, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()

	if limit <= 0 || limit > 500 {
		limit = 100
	}

	all := make([]domain.TaskItem, 0, len(s.items))
	for _, item := range s.items {
		if item.Seq > cursor {
			all = append(all, item)
		}
	}

	sort.Slice(all, func(i, j int) bool {
		return all[i].Seq < all[j].Seq
	})

	hasMore := len(all) > limit
	if hasMore {
		all = all[:limit]
	}

	nextCursor := cursor
	if len(all) > 0 {
		nextCursor = all[len(all)-1].Seq
	} else if s.seq > cursor {
		nextCursor = s.seq
	}

	return domain.PullResponse{
		Items:      all,
		NextCursor: nextCursor,
		HasMore:    hasMore,
	}, nil
}

func (s *MemoryStore) load() error {
	raw, err := os.ReadFile(s.dataFile)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil
		}
		return err
	}
	var snap snapshot
	if err := json.Unmarshal(raw, &snap); err != nil {
		return err
	}
	s.seq = snap.Seq
	if snap.Items != nil {
		s.items = snap.Items
	}
	if snap.Applied != nil {
		s.applied = snap.Applied
	}
	return nil
}

func (s *MemoryStore) saveLocked() error {
	dir := filepath.Dir(s.dataFile)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	raw, err := json.MarshalIndent(snapshot{
		Seq:     s.seq,
		Items:   s.items,
		Applied: s.applied,
	}, "", "  ")
	if err != nil {
		return err
	}
	tmp := s.dataFile + ".tmp"
	if err := os.WriteFile(tmp, raw, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, s.dataFile)
}

package store

import (
	"fmt"
	"path/filepath"
	"sync"
	"testing"

	"github.com/HussienGhazal/offline-first-sync-kit/backend/internal/domain"
)

func TestIdempotencyAndOptimisticConflict(t *testing.T) {
	s, err := NewMemoryStore("")
	if err != nil {
		t.Fatalf("new store: %v", err)
	}

	// 1. Apply initial mutation
	resp, err := s.ApplyBatch([]domain.Mutation{{
		MutationID:    "m-1",
		ItemID:        "item-1",
		Operation:     domain.OpUpsert,
		ClientVersion: 0,
		Title:         "Draft report",
		Status:        "open",
	}})
	if err != nil {
		t.Fatalf("apply m-1: %v", err)
	}
	if got := resp.Results[0].Outcome; got != domain.StatusApplied {
		t.Fatalf("expected applied, got %q", got)
	}
	if got := resp.Results[0].ServerItem.Version; got != 1 {
		t.Fatalf("expected version 1, got %d", got)
	}

	// 2. Retry same mutation_id -> duplicate (no version bump)
	dup, err := s.ApplyBatch([]domain.Mutation{{
		MutationID:    "m-1",
		ItemID:        "item-1",
		Operation:     domain.OpUpsert,
		ClientVersion: 0,
		Title:         "Draft report",
		Status:        "open",
	}})
	if err != nil {
		t.Fatalf("retry m-1: %v", err)
	}
	if got := dup.Results[0].Outcome; got != domain.StatusDuplicate {
		t.Fatalf("expected duplicate, got %q", got)
	}
	if got := dup.Cursor; got != 1 {
		t.Fatalf("expected cursor to remain 1, got %d", got)
	}

	// 3. Stale client version -> conflict with authoritative server item
	conf, err := s.ApplyBatch([]domain.Mutation{{
		MutationID:    "m-2",
		ItemID:        "item-1",
		Operation:     domain.OpUpsert,
		ClientVersion: 0,
		Title:         "Stale overwrite",
	}})
	if err != nil {
		t.Fatalf("apply m-2: %v", err)
	}
	if got := conf.Results[0].Outcome; got != domain.StatusConflict {
		t.Fatalf("expected conflict, got %q", got)
	}
	if conf.Results[0].ServerItem == nil || conf.Results[0].ServerItem.Title != "Draft report" {
		t.Fatalf("expected authoritative server item 'Draft report', got %+v", conf.Results[0].ServerItem)
	}
}

func TestPullSincePaginationAndPersistence(t *testing.T) {
	file := filepath.Join(t.TempDir(), "state.json")
	s, err := NewMemoryStore(file)
	if err != nil {
		t.Fatalf("new store: %v", err)
	}

	muts := make([]domain.Mutation, 0, 5)
	for i := 1; i <= 5; i++ {
		muts = append(muts, domain.Mutation{
			MutationID:    fmt.Sprintf("m-%d", i),
			ItemID:        fmt.Sprintf("item-%d", i),
			Operation:     domain.OpUpsert,
			ClientVersion: 0,
			Title:         fmt.Sprintf("Task %d", i),
		})
	}
	if _, err := s.ApplyBatch(muts); err != nil {
		t.Fatalf("apply batch: %v", err)
	}

	// Reload from disk snapshot
	reloaded, err := NewMemoryStore(file)
	if err != nil {
		t.Fatalf("reload store: %v", err)
	}

	page1, err := reloaded.PullSince(0, 2)
	if err != nil {
		t.Fatalf("pull page1: %v", err)
	}
	if len(page1.Items) != 2 || !page1.HasMore || page1.NextCursor != 2 {
		t.Fatalf("unexpected page1: %+v", page1)
	}

	page2, err := reloaded.PullSince(page1.NextCursor, 10)
	if err != nil {
		t.Fatalf("pull page2: %v", err)
	}
	if len(page2.Items) != 3 || page2.HasMore || page2.NextCursor != 5 {
		t.Fatalf("unexpected page2: %+v", page2)
	}
}

func TestConcurrentPushesRaceSafe(t *testing.T) {
	s, err := NewMemoryStore("")
	if err != nil {
		t.Fatalf("new store: %v", err)
	}

	var wg sync.WaitGroup
	for i := 0; i < 32; i++ {
		i := i
		wg.Add(1)
		go func() {
			defer wg.Done()
			_, err := s.ApplyBatch([]domain.Mutation{{
				MutationID:    fmt.Sprintf("race-m-%d", i),
				ItemID:        fmt.Sprintf("race-item-%d", i),
				Operation:     domain.OpUpsert,
				ClientVersion: 0,
				Title:         fmt.Sprintf("Concurrent %d", i),
			}})
			if err != nil {
				t.Errorf("concurrent push %d failed: %v", i, err)
			}
		}()
	}
	wg.Wait()

	pull, err := s.PullSince(0, 100)
	if err != nil {
		t.Fatalf("pull: %v", err)
	}
	if len(pull.Items) != 32 || pull.NextCursor != 32 {
		t.Fatalf("expected 32 items and cursor 32, got %d / %d", len(pull.Items), pull.NextCursor)
	}
}

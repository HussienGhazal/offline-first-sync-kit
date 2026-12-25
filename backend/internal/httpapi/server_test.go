package httpapi

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/HussienGhazal/offline-first-sync-kit/backend/internal/auth"
	"github.com/HussienGhazal/offline-first-sync-kit/backend/internal/domain"
	"github.com/HussienGhazal/offline-first-sync-kit/backend/internal/store"
)

func TestSyncEndpointsEndToEnd(t *testing.T) {
	st, err := store.NewMemoryStore("")
	if err != nil {
		t.Fatalf("new store: %v", err)
	}
	srv := NewServer(st, auth.NewSigner("integration-test-secret"))

	// Unauthenticated push must fail with 401
	unauthReq := httptest.NewRequest(http.MethodPost, "/api/v1/sync/push", bytes.NewBufferString(`{"mutations":[]}`))
	unauthRec := httptest.NewRecorder()
	srv.ServeHTTP(unauthRec, unauthReq)
	if unauthRec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401, got %d", unauthRec.Code)
	}

	// Issue token
	tokReq := httptest.NewRequest(http.MethodPost, "/api/v1/auth/token", bytes.NewBufferString(`{"device_id":"tablet-1"}`))
	tokRec := httptest.NewRecorder()
	srv.ServeHTTP(tokRec, tokReq)
	if tokRec.Code != http.StatusOK {
		t.Fatalf("token status=%d body=%s", tokRec.Code, tokRec.Body.String())
	}
	var tokResp struct {
		Token string `json:"token"`
	}
	if err := json.Unmarshal(tokRec.Body.Bytes(), &tokResp); err != nil {
		t.Fatalf("decode token: %v", err)
	}

	// Push mutation
	pushBody, _ := json.Marshal(domain.PushRequest{
		Mutations: []domain.Mutation{{
			MutationID:    "mut-100",
			ItemID:        "order-1",
			Operation:     domain.OpUpsert,
			ClientVersion: 0,
			Title:         "Order #1",
			Status:        "pending",
		}},
	})
	pushReq := httptest.NewRequest(http.MethodPost, "/api/v1/sync/push", bytes.NewReader(pushBody))
	pushReq.Header.Set("Authorization", "Bearer "+tokResp.Token)
	pushRec := httptest.NewRecorder()
	srv.ServeHTTP(pushRec, pushReq)
	if pushRec.Code != http.StatusOK {
		t.Fatalf("push status=%d body=%s", pushRec.Code, pushRec.Body.String())
	}
	var pushResp domain.PushResponse
	if err := json.Unmarshal(pushRec.Body.Bytes(), &pushResp); err != nil {
		t.Fatalf("decode push: %v", err)
	}
	if len(pushResp.Results) != 1 || pushResp.Results[0].Outcome != domain.StatusApplied {
		t.Fatalf("unexpected push resp: %+v", pushResp)
	}

	// Pull delta
	pullReq := httptest.NewRequest(http.MethodGet, "/api/v1/sync/pull?since=0&limit=50", nil)
	pullReq.Header.Set("Authorization", "Bearer "+tokResp.Token)
	pullRec := httptest.NewRecorder()
	srv.ServeHTTP(pullRec, pullReq)
	if pullRec.Code != http.StatusOK {
		t.Fatalf("pull status=%d body=%s", pullRec.Code, pullRec.Body.String())
	}
	var pullResp domain.PullResponse
	if err := json.Unmarshal(pullRec.Body.Bytes(), &pullResp); err != nil {
		t.Fatalf("decode pull: %v", err)
	}
	if len(pullResp.Items) != 1 || pullResp.NextCursor != 1 || pullResp.Items[0].Title != "Order #1" {
		t.Fatalf("unexpected pull resp: %+v", pullResp)
	}
}

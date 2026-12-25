package auth

import (
	"errors"
	"strings"
	"testing"
	"time"
)

func TestSignAndVerify(t *testing.T) {
	now := time.Date(2026, 12, 25, 12, 0, 0, 0, time.UTC)
	signer := NewSigner("test-secret-key").WithClock(func() time.Time { return now })

	token, err := signer.Sign("device-01", 15*time.Minute)
	if err != nil {
		t.Fatalf("sign failed: %v", err)
	}

	claims, err := signer.Verify(token)
	if err != nil {
		t.Fatalf("verify failed: %v", err)
	}
	if claims.Sub != "device-01" {
		t.Fatalf("expected sub device-01, got %q", claims.Sub)
	}
}

func TestVerifyRejectsTamperedToken(t *testing.T) {
	signer := NewSigner("test-secret-key")
	token, err := signer.Sign("device-01", time.Hour)
	if err != nil {
		t.Fatalf("sign failed: %v", err)
	}

	parts := strings.Split(token, ".")
	tampered := parts[0] + "." + parts[1] + "a." + parts[2]
	if _, err := signer.Verify(tampered); !errors.Is(err, ErrInvalidToken) {
		t.Fatalf("expected ErrInvalidToken, got %v", err)
	}
}

func TestVerifyRejectsExpiredToken(t *testing.T) {
	base := time.Date(2026, 12, 25, 12, 0, 0, 0, time.UTC)
	signer := NewSigner("test-secret-key").WithClock(func() time.Time { return base })
	token, err := signer.Sign("device-01", time.Minute)
	if err != nil {
		t.Fatalf("sign failed: %v", err)
	}

	signer.WithClock(func() time.Time { return base.Add(2 * time.Minute) })
	if _, err := signer.Verify(token); !errors.Is(err, ErrExpiredToken) {
		t.Fatalf("expected ErrExpiredToken, got %v", err)
	}
}

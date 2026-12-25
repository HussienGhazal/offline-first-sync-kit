package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/HussienGhazal/offline-first-sync-kit/backend/internal/auth"
	"github.com/HussienGhazal/offline-first-sync-kit/backend/internal/httpapi"
	"github.com/HussienGhazal/offline-first-sync-kit/backend/internal/store"
)

func main() {
	logger := slog.New(slog.NewJSONHandler(os.Stdout, nil))

	port := envOrDefault("PORT", "8080")
	dataFile := os.Getenv("DATA_FILE")
	jwtSecret := os.Getenv("JWT_SECRET")
	if jwtSecret == "" {
		// Ephemeral CSPRNG secret for local demos when JWT_SECRET is not provided.
		buf := make([]byte, 32)
		if _, err := rand.Read(buf); err != nil {
			logger.Error("failed to generate ephemeral jwt secret", "err", err)
			os.Exit(1)
		}
		jwtSecret = hex.EncodeToString(buf)
		logger.Warn("JWT_SECRET not set; using ephemeral secret for this run")
	}

	st, err := store.NewMemoryStore(dataFile)
	if err != nil {
		logger.Error("failed to initialize store", "err", err)
		os.Exit(1)
	}

	srv := &http.Server{
		Addr:              ":" + port,
		Handler:           httpapi.NewServer(st, auth.NewSigner(jwtSecret)),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      10 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	go func() {
		logger.Info("sync backend listening", "addr", srv.Addr, "data_file", dataFile)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			logger.Error("server error", "err", err)
			stop()
		}
	}()

	<-ctx.Done()
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := srv.Shutdown(shutdownCtx); err != nil {
		logger.Error("graceful shutdown failed", "err", err)
		os.Exit(1)
	}
	logger.Info("sync backend stopped cleanly")
}

func envOrDefault(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

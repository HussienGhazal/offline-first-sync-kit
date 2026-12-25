FROM golang:1.22-alpine AS builder

WORKDIR /src
COPY go.mod ./
COPY cmd ./cmd
COPY internal ./internal

RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /out/sync-server ./cmd/server

FROM alpine:3.20

RUN adduser -D -H -s /sbin/nologin appuser
WORKDIR /app
RUN mkdir -p /data && chown appuser:appuser /data

COPY --from=builder /out/sync-server /app/sync-server

USER appuser
EXPOSE 8080

HEALTHCHECK --interval=15s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -qO- http://127.0.0.1:8080/healthz || exit 1

ENTRYPOINT ["/app/sync-server"]

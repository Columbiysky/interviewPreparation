---
name: go-microservices
description: Write production Go services and tooling.
version: 1.0.0
license: MIT
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [golang, microservices]
    related_skills: [grpc-services, kafka-messaging, postgres-db, cicd-pipelines]
---
# Go Microservices

## Procedure
1. Layout: `cmd/<svc>/main.go`, `internal/{api,service,repo}`, `proto/`. Interfaces at the consumer side.
2. Config from env (`envconfig`/`koanf`), logging via `log/slog`, metrics/tracing via OpenTelemetry.
3. Pass `context.Context` first; set timeouts on `http.Server`, `http.Client`, DB calls.
4. Graceful shutdown: `signal.NotifyContext`, `server.Shutdown(ctx)`, `errgroup` for goroutines.
5. Wrap errors with `fmt.Errorf("...: %w", err)`; check with `errors.Is/As`.
6. DB: `pgx/v5` + `pgxpool`; Kafka: `franz-go` or `segmentio/kafka-go`; ClickHouse: `clickhouse-go/v2`.
7. Tests: table-driven, `testcontainers-go` for Postgres/Kafka/ClickHouse.

## Pitfalls
- Goroutine leaks (no cancel path), shared mutable state without sync.
- Loop variable capture on Go < 1.22.
- `http.DefaultClient` has no timeout.

## Verification
- `go vet ./... && golangci-lint run && go test -race ./...`
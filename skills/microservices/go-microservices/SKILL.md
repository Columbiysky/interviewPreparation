---
name: go-microservices
description: "Use when building Go services on Postgres and Kafka."
version: 1.0.0
author: Hermes Agent
license: MIT
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [go, golang, microservices, postgres, pgx, kafka, franz-go, highload]
    related_skills: [local-docker-stacks, dotnet-microservices, postgres-highload, kafka-messaging]
---

# Go microservices (Go 1.27)

High-load Go service patterns on Postgres + Kafka. Code blocks compiled and run against Go 1.27.4,
pgx v5.13.0, franz-go v1.22.4, Postgres 19.0, Kafka 4.3.

## When to Use

- Writing/reviewing a Go service on Postgres (pgx) and/or Kafka (franz-go)
- Adding graceful shutdown, health endpoints, pprof, OTel, bounded concurrency
- Don't use for: C# services (`dotnet-microservices`), storage tuning (`postgres-highload`)

## Layout

```
cmd/<service>/main.go     # flag/env parsing, wiring, run() returning error
internal/<feature>/       # handler + service + repository per feature
internal/platform/pg/     # pgxpool constructor, tx helper
internal/platform/kafka/   # producer/consumer constructors
migrations/               # goose (github.com/pressly/goose/v3 v3.30.2) or golang-migrate SQL files
```

Keep `main` thin: `func main() { if err := run(); err != nil { log.Fatal(err) } }` so everything is testable and `defer`s actually run.

## HTTP server

Go 1.22+ `net/http` patterns are enough for JSON microservices (no router dependency needed):

```go
mux := http.NewServeMux()
mux.HandleFunc("GET /orders/{id}", getOrder)          // r.PathValue("id")
mux.HandleFunc("POST /orders", createOrder)

srv := &http.Server{
    Addr:              ":8080",
    Handler:           mux,
    ReadHeaderTimeout: 5 * time.Second,   // Slowloris protection, always set
    ReadTimeout:       15 * time.Second,
    WriteTimeout:      30 * time.Second,
    IdleTimeout:       60 * time.Second,
}
```

- `http.MaxBytesReader(w, r.Body, 1<<20)` on every write endpoint.
- Handlers take `ctx := r.Context()` and pass it down; a client disconnect cancels it.
- JSON via `encoding/json` is fine; for >50k rps hot paths consider `json/v2` or codegen (`easyjson`, `sonic`).

## Postgres: pgxpool (verified)

```go
cfg, err := pgxpool.ParseConfig("postgres://postgres:postgres@127.0.0.1:15432/interview?sslmode=disable")
cfg.MaxConns = 50
cfg.MinConns = 5
cfg.MaxConnLifetime = time.Hour
cfg.MaxConnIdleTime = 30 * time.Minute
cfg.HealthCheckPeriod = 30 * time.Second

pool, err := pgxpool.NewWithConfig(ctx, cfg)
defer pool.Close()

var n int
err = pool.QueryRow(ctx, "SELECT count(*) FROM jobs").Scan(&n)

// jsonb column: pass a Go map/struct, pgx marshals it via JSONCodec
var id int64
err = pool.QueryRow(ctx,
    "INSERT INTO jobs (payload) VALUES ($1) RETURNING id",
    map[string]string{"probe": "go"}).Scan(&id)

// N statements in one round trip
batch := &pgx.Batch{}
batch.Queue("UPDATE jobs SET state = $1 WHERE id = $2", "batched", id)
err = pool.SendBatch(ctx, batch).Close()
```

- Pool math: `MaxConns × pods ≤ max_connections`. Default Postgres has 100.
- `pgx.ErrNoRows` means not found — map it to 404, don't log it as an error.
- Use `pgx.Tx` via `pool.BeginFunc(ctx, func(tx pgx.Tx) error {...})`; retry on SQLSTATE `40001`/`40P01`.
- `sql.DB` + `database/sql` only if a library demands it; pgx native is faster and typed.
- Optional tracing: `github.com/exaring/otelpgx` v0.14.0 wraps a `pgxpool.Config`.

## Kafka with franz-go (verified)

```go
import "github.com/twmb/franz-go/pkg/kgo"

producer, err := kgo.NewClient(
    kgo.SeedBrokers("127.0.0.1:29092"),
    kgo.RequiredAcks(kgo.AllISRAcks()),
    // Idempotent produce is the franz-go default; undo with kgo.DisableIdempotentWrite().
    kgo.ProducerBatchCompression(kgo.Lz4Compression()),
    kgo.RecordPartitioner(kgo.StickyKeyPartitioner(nil)),
)

rec := &kgo.Record{Topic: "orders", Key: []byte("probe-go"), Value: []byte("hello from go")}
err = producer.ProduceSync(ctx, rec).FirstErr()   // rec.Partition and rec.Offset set on success
```

> There is no `kgo.EnableIdempotentWrite()` in franz-go — it does not compile. Idempotence is on by default.

Consumer with a group and manual commit:

```go
consumer, err := kgo.NewClient(
    kgo.SeedBrokers("127.0.0.1:29092"),
    kgo.ConsumerGroup("go-probe"),
    kgo.ConsumeTopics("orders"),
    kgo.DisableAutoCommit(),
)
defer consumer.Close()

for {
    fetches := consumer.PollFetches(ctx)
    if fetches.IsClientClosed() || ctx.Err() != nil {
        break
    }
    fetches.EachError(func(t string, p int32, err error) { log.Error("fetch", "topic", t, "partition", p, "err", err) })
    fetches.EachRecord(func(r *kgo.Record) {
        handle(r)                                 // idempotent by event id
    })
    if err := consumer.CommitUncommittedOffsets(ctx); err != nil {
        log.Error("commit", "err", err)
    }
}
```

- Use `ProduceSync` for per-record guarantees; `producer.Produce(ctx, rec, cb)` for pipelined throughput.
- `CommitUncommittedOffsets` commits everything returned by the last polls — commit only after handling.
- `kgo.AllowAutoTopicCreation()` is off by default: a typo'd topic name blocks instead of silently creating one.

## Concurrency and shutdown

```go
g, ctx := errgroup.WithContext(ctx)
g.Go(func() error { return srv.ListenAndServe() })          // returns ErrServerClosed on Shutdown
g.Go(func() error { <-ctx.Done(); shutdownCtx, cancel := context.WithTimeout(context.Background(), 15*time.Second); defer cancel(); return srv.Shutdown(shutdownCtx) })
if err := g.Wait(); err != nil && !errors.Is(err, http.ErrServerClosed) { return err }
```

- `golang.org/x/sync` v0.25.0: `errgroup` for structured goroutines, `semaphore.Weighted` for bounded parallelism.
- Never start an unbounded goroutine per message; use a worker pool of `runtime.GOMAXPROCS(0)` to a few hundred with a buffered channel and block the producer side (backpressure).
- `signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)` — on Windows SIGTERM does not exist, Ctrl+C is `os.Interrupt`.
- Loop variable capture is per-iteration since Go 1.22; `defer` inside a loop still runs at function exit (closure bug is gone, resource leak is not).

## Runtime tuning for containers

- `GOMEMLIMIT` (soft memory limit, e.g. 90% of the container limit) instead of old `GOGC` tweaks; set both only when you know why.
- `automaxprocs` (`go.uber.org/automaxprocs`) when CPU limits are set in k8s — Go ≤1.25 read host CPUs; verify whether your Go version sets it automatically.
- `pprof` on a separate localhost/ops port: `import _ "net/http/pprof"`; `go tool pprof` for CPU/heap.
- Export `runtime/metrics` or OTel runtime instrumentation (goroutines, GC pause, heap) — a rising goroutine count is the first sign of a leak.

## Observability

`go.opentelemetry.io/otel` v1.48.0 + `otlpmetricgrpc`/`otlptracegrpc`. Propagate `traceparent` through Kafka record
headers manually (inject on produce, extract on consume) — Kafka has no built-in trace context.
Logs with `log/slog`: JSON handler, `slog.Group("trace", "id", traceID)`, request-scoped attrs.
Metrics: `orders_processed_total{result}`, `kafka_lag_seconds`, handler duration histogram.

## Testing

- `httptest.NewServer` / `httptest.NewRecorder` for handlers; pure functions (like `greeting`) tested directly.
- `testcontainers-go` v0.45.0 for Postgres (`postgres.Run(...)`), or point at the compose stack via env DSN.
- `go test ./... -race -count=1` in CI; `-race` needs cgo on some platforms (on Windows use `CGO_ENABLED=1` + gcc).
- Benchmarks: `go test -bench . -benchmem` to keep allocations per request flat.

## Pitfalls

- Ignoring the error from `pool.QueryRow(...).Scan(...)` hides `ErrNoRows` and DB errors alike.
- `context.Background()` deep in a repository on the hot path: the request deadline stops applying and a slow query outlives the client.
- Reusing one `kgo.Client` after `Close()` panics/no-ops; create per lifetime.
- `go build ./...` from a monorepo root without a `go.work` entry fails with `directory prefix . does not contain modules` — run inside the module or add it to `go.work`.
- `localhost` in DSN/seed brokers on Windows can hit `::1`; use `127.0.0.1`.
- `time.AfterFunc`/`time.Tick` in loops allocate timers that leak — `time.Ticker` + `defer Stop()`.

## Verification

- `go vet ./... && go build ./... && go test ./... -race -count=1` all pass.
- Run against the compose stack: HTTP routes answer, row is in Postgres, record is in the topic (`kafka-consumer-groups.sh --describe --group <g>` lag → 0).
- `go tool pprof` or OTel runtime metrics confirm goroutine count is stable under load.

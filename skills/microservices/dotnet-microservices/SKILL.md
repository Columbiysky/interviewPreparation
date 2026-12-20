---
name: dotnet-microservices
description: "Use when building C# services on Postgres and Kafka."
version: 1.0.0
author: Hermes Agent
license: MIT
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [csharp, dotnet, microservices, postgres, kafka, npgsql, highload]
    related_skills: [local-docker-stacks, go-microservices, postgres-highload, kafka-messaging]
---

# C# microservices (.NET 10)

Patterns for high-load C# services on Postgres + Kafka. Every code block here was compiled and
run against .NET SDK 10.0.405 (net10.0), Npgsql 11.0.0, Confluent.Kafka 2.16.0, Postgres 19.0 and
Kafka 4.3. It does not cover ASP.NET UI work.

## When to Use

- Writing or reviewing a C# service that reads/writes Postgres and/or produces/consumes Kafka
- Adding health checks, graceful shutdown, OpenTelemetry or background consumers to a .NET host
- Deciding between raw Npgsql and EF Core for a hot path
- Don't use for: Go services (`go-microservices`), schema/index/index tuning itself (`postgres-highload`)

## Service shape

```
src/<Service>/
  Program.cs            # composition root only, no business logic
  <Feature>/            # vertical slice: endpoint + handler + SQL
  Data/                 # NpgsqlDataSource factory, SQL constants
  Messaging/            # Kafka producer wrapper, BackgroundService consumer
  Migrations/           # versioned SQL files; never auto-migrate on app start in prod
tests/<Service>.Tests/
```

- One project per deployable. Share event/DTO contracts via a referenced `Contracts` project, never copy-paste them.
- `CancellationToken` flows from request/`stoppingToken` into every async call.

## Postgres: pooled data source (verified)

```csharp
using System.Text.Json;
using Npgsql;

var csb = new NpgsqlConnectionStringBuilder
{
    Host = "127.0.0.1", Port = 15432, Username = "postgres", Password = "postgres",
    Database = "interview",
    MaxPoolSize = 50, MinPoolSize = 5,
    Timeout = 5,            // connect timeout, seconds
    CommandTimeout = 10,    // server-side statement timeout, seconds
    ApplicationName = "orders-api",
};

await using var dataSource = NpgsqlDataSource.Create(csb.ConnectionString);

await using var cmd = dataSource.CreateCommand(
    "INSERT INTO jobs (payload) VALUES ($1) RETURNING id");
cmd.Parameters.AddWithValue(JsonDocument.Parse("{\"probe\":\"csharp\"}").RootElement); // jsonb, no cast needed
var id = await cmd.ExecuteScalarAsync();
```

- Register `NpgsqlDataSource` as a **singleton**. Creating it per request destroys the pool.
- Pool math: `MaxPoolSize × replicas ≤ max_connections − superuser_reserved`. Stock `max_connections=100` on the official image; 10 pods × 50 would exhaust it — lower `MaxPoolSize` or put PgBouncer in front (see `postgres-highload`).
- Raw Npgsql for hot paths and bulk SQL; `Npgsql.EntityFrameworkCore.PostgreSQL` (11.0.0) for CRUD-heavy slices only. With EF: `AsNoTracking()`, `AddDbContextPool`, `Include` only when needed.
- Background workers are singletons — `IServiceScopeFactory.CreateScope()` per message before touching scoped services (DbContext is scoped).

## Kafka: producer (verified)

```csharp
using Confluent.Kafka;

var cfg = new ProducerConfig
{
    BootstrapServers = "127.0.0.1:29092",
    Acks = Acks.All,
    EnableIdempotence = true,            // needs Acks.All; retries default is effectively infinite
    CompressionType = CompressionType.Lz4,
    LingerMs = 5,                        // tiny batch window = throughput without visible latency
};
using var producer = new ProducerBuilder<string, string>(cfg).Build();

var dr = await producer.ProduceAsync("orders", new Message<string, string>
{
    Key = "probe-cs",
    Value = "hello from csharp",
});
// dr.Partition.Value, dr.Offset.Value are now assigned
```

- Use `ProduceAsync` for correctness-critical or low-rate paths. For throughput, `Produce(msg, deliveryReport => …)` then `producer.Flush(TimeSpan.FromSeconds(5))` on shutdown — never `.Result` inside async code.
- Producer is thread-safe: one singleton per process. `Dispose()` flushes.
- The key decides the partition and therefore the ordering. Same aggregate id → same key → same partition.

## Kafka: consumer worker (verified)

```csharp
var ccfg = new ConsumerConfig
{
    BootstrapServers = "127.0.0.1:29092",
    GroupId = "orders-api",
    AutoOffsetReset = AutoOffsetReset.Earliest,
    EnableAutoCommit = false,
    EnableAutoOffsetStore = false,       // we commit only after handling succeeds
};
using var consumer = new ConsumerBuilder<string, string>(ccfg).Build();
consumer.Subscribe("orders");

while (!ct.IsCancellationRequested)
{
    var result = consumer.Consume(ct);     // ct is the BackgroundService stoppingToken
    if (result is null) continue;          // rebalance/timeout -> no message
    try
    {
        await HandleAsync(result.Message, ct);
        consumer.StoreOffset(result);      // commit after success = at-least-once
    }
    catch (Exception ex)
    {
        // publish to retry topic / DLQ, then store offset so the partition is not blocked
    }
}
consumer.Close();                          // commits stored offsets, leaves the group cleanly
```

- One consumer loop per consumer instance — it is not thread-safe. Scale out with replicas/partitions, not threads.
- Handle rebalances: `SetPartitionsLostHandler` / `SetPartitionsRevokedHandler` if you keep per-partition state.
- Idempotent handlers (dedupe on event id) are required with at-least-once delivery.

## DB → Kafka: transactional outbox

Business rows and events must not be written in two unrelated steps. Insert an `outbox` row
(`id, topic, key, payload jsonb, created_at, published_at`) in the same DB transaction as the state change;
a `BackgroundService` polls it with `SELECT … WHERE published_at IS NULL ORDER BY id FOR UPDATE SKIP LOCKED LIMIT 100`,
publishes, then stamps `published_at`. Kafka being down then delays events instead of losing them.

## Reliability and lifetime

```csharp
builder.Services.AddHttpClient<BillingClient>(c => c.BaseAddress = new Uri("http://billing"))
    .AddStandardResilienceHandler();   // Microsoft.Extensions.Http.Resilience 11.1.0: timeout, retry+jitter, breaker, bulkhead

builder.Services.AddHealthChecks();
app.MapHealthChecks("/health/live",  new() { Predicate = _ => false });             // process only
app.MapHealthChecks("/health/ready", new() { Predicate = r => r.Tags.Contains("ready") });

builder.Services.Configure<HostOptions>(o => o.ShutdownTimeout = TimeSpan.FromSeconds(20));
```

- Liveness must not touch Postgres/Kafka — a dependency blip would restart-loop every pod.
- Every external call needs a timeout; `AddStandardResilienceHandler()` already sets per-attempt and total timeouts.

## Observability

`OpenTelemetry.Extensions.Hosting` 1.22.0 + `OpenTelemetry.Instrumentation.AspNetCore` 1.22.0: traces for
ASP.NET Core, `ActivitySource` from Npgsql (add it to the tracer provider), custom `ActivitySource` per
outbound call (Kafka producer span carrying `messaging.system=kafka`, key as `messaging.kafka.message-key`).
Metrics via `System.Diagnostics.Metrics`: counter `orders_processed_total{result}`, histogram `order_latency_ms`.
Logs: structured, include `Activity.Current?.TraceId` and `tenant_id`, never log payloads wholesale.

## High-load checklist

- `System.Text.Json` source generation (`[JsonSerializable]` context) for hot request/event serialization.
- Keep payloads small: Kafka default `max.message.bytes` is ~1 MB; big blobs go to S3/object storage with a reference in the event.
- Avoid allocating > 85 KB objects per call (LOH + Gen2 pressure); use `ArrayPool<byte>` / streaming.
- Server GC + TieredPGO are the defaults for `Microsoft.NET.Sdk.Web`; `DOTNET_TieredPGO=1` and `ServerGarbageCollection=true` are expected in containers.
- Cache reference data with `IMemoryCache` + expiry, not unbounded static dictionaries.

## Pitfalls

- `localhost` in `BootstrapServers` on Windows: librdkafka resolves `::1` first, logs a connection failure and only then falls back to IPv4 (seen in the probe run). Use `127.0.0.1` or a DNS name.
- `EnableAutoCommit=true` can lose messages (offset committed before your handler finishes). Disable it and store after success.
- `Program` must be `public partial class Program { }` for `WebApplicationFactory<Program>` integration tests.
- `dotnet` CLI output is localized (Russian on this machine: `Сборка успешно завершена`). Never grep English strings in scripts; parse exit codes or use `--nologo -v q`.
- A `BackgroundService` that throws out of `ExecuteAsync` stops the host silently in some versions — wrap the loop body in try/catch and log.
- `NpgsqlDataSource` is `IAsyncDisposable`; dispose it in tests, keep it alive for the process lifetime in production.

## Verification

- `dotnet build <solution> -c Debug` returns 0 with no warnings you introduced.
- `dotnet test <solution>` passes; integration tests use Testcontainers (`Testcontainers.PostgreSql` 4.17.0) against the real engine, not a mock.
- Run against the compose stack: request succeeds, row visible in Postgres, record visible in the topic (`kafka-console-consumer.sh` or kafka-ui at :8080), `--describe --group` lag stays near 0.

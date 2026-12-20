---
name: highload-patterns
description: "Use when designing resilient distributed high-load flows."
version: 1.0.0
author: Hermes Agent
license: MIT
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [distributed-systems, resilience, backpressure, idempotency, outbox, observability, capacity, highload]
    related_skills: [kafka-messaging, postgres-highload, clickhouse-analytics, dotnet-microservices, go-microservices]
---

# Distributed high-load patterns

Cross-cutting rules for the whole service mesh: what keeps a request path fast and a system alive
when one dependency is slow, down, or lying. Language-specific code lives in the C#/Go skills;
this one is the checklist you apply before writing either.

## When to Use

- Designing a new flow that crosses >1 service, DB, cache or broker
- A peak-traffic incident: retry storms, queue backlog, cascading timeouts, connection exhaustion
- Choosing between sync call, async event, saga, or cache
- Don't use for: single-service internals (language skills), storage schemas (`postgres-highload`, `clickhouse-analytics`)

## Latency and failure budget on every hop

1. **Deadline first.** Each incoming request gets a deadline (e.g. 500 ms p99); every outbound call gets a timeout ≤ remaining budget. Propagate the deadline via context (Go `context.WithTimeout`, C# `CancellationToken` + `HttpClient.Timeout` per client, gRPC deadline header).
2. **Timeout every dependency.** No infinite waits: HTTP client timeout, SQL `CommandTimeout` / `statement_timeout`, Kafka poll bounded, cache op timeout.
3. **Nested timeouts must shrink.** Client timeout > gateway timeout > service timeout > DB timeout. A database query allowed to run longer than the caller's patience just burns resources on a dead request.
4. **Retry only idempotent operations**, with exponential backoff + jitter, a max attempt count (2–3), and a retry budget (≤ 10–20% of traffic). Retries without jitter synchronise clients into bursts; retries at every layer multiply (3 layers × 3 attempts = 27 calls). One layer owns retries, the rest fail fast.
5. **Circuit breaker + bulkhead.** After N failures in a window, open and fail fast for T seconds; cap concurrent calls to each dependency (semaphore) so one slow dependency cannot take all workers. In .NET `AddStandardResilienceHandler()` covers timeout/retry/breaker/bulkhead; in Go use `golang.org/x/sync/semaphore` + a small breaker.
6. **Load shedding beats collapse.** At overload return 429/503 quickly (before spending the budget) for low-priority traffic; keep readiness false so the LB stops routing.

## Idempotency and delivery semantics

- Assume **at-least-once** everywhere (HTTP retries, Kafka redelivery, queue visibility timeouts). Handlers dedupe on a stable id (`event_id`, `Idempotency-Key`): unique constraint in Postgres, Redis `SETNX` with TTL, or an `inbox` table checked in the same transaction as the effect.
- For client-facing writes, accept `Idempotency-Key` header, store the first response, replay it on repeat.
- Make state transitions conditional (`UPDATE … WHERE status='pending'`) so double processing is a no-op.
- Exactly-once is an end-to-end property of idempotent handlers, not a broker setting.

## Consistency across services

- **Transactional outbox** for DB → event (same transaction writes state + outbox row; poller with `FOR UPDATE SKIP LOCKED`; publish; mark sent). Consumer side: inbox/dedupe. This is the default for "write then notify".
- **Saga** when a business transaction spans services. Orchestrator (explicit state machine, easier to debug) vs choreography (events only, fewer moving parts). Every step has a compensating action and a timeout; design compensation before the happy path.
- Prefer **eventual consistency** with explicit states (`PENDING` → `CONFIRMED`) over distributed locks. If you must lock across services, use a lease with a TTL and fencing token (Redis/Zookeeper/etcd), never a lock that never expires.
- Read-your-writes: route the just-wrote user to the primary/read model that already saw the write, or return "pending" — do not promise immediate consistency from an async replica.
- CQRS: write model normalised in Postgres; read model built from events into a store shaped for the query (Postgres materialised table, Redis, ClickHouse). Rebuildable from the log is the test.

## Caching

- Cache-aside with TTL + explicit invalidation on write (event-driven or delete-on-write). Never only TTL for data that must be correct now.
- **Stampede protection**: on a miss, one caller recomputes while others wait (`singleflight` in Go, `Lazy<T>`/lock in C#) or serve stale while revalidating.
- Negative caching is dangerous — cap TTL to seconds; long negative TTLs hide new data.
- Key design: include tenant + version/etag; a cache key without a tenant is a cross-tenant leak.

## Capacity and backpressure

- **Little's law**: concurrency = arrival rate × latency. 2 000 rps at 50 ms = 100 in flight — size pools, worker counts and thread counts from that, not from guesses.
- Kafka: partition count = max consumer parallelism; consumer lag is the buy signal. Keep message handling bounded (worker pool sized to pool/DB capacity) — never spawn a goroutine per message.
- Always have a **bounded queue** between producer and worker (buffered channel, `BlockingCollection`, `System.Threading.Channels` with bounded capacity, `max.poll.records`). If the queue is full, slow the producer — do not drop silently or grow without limit.
- Connection pools: sum of pools across replicas must fit the DB's `max_connections` (see `postgres-highload`).
- Precompute and cache reference data; heavy aggregations belong in ClickHouse (pre-aggregated MVs), not on the request path.

## Observability of the flow

- RED per endpoint/job: **R**ate, **E**rror ratio, **D**uration (p50/p95/p99). USE for infra: Utilisation, Saturation, Errors.
- Every request/event carries a trace id (`traceparent`); Kafka records carry it in headers; log lines include `trace_id`, `tenant_id`, `event_id`.
- Alert on symptoms users feel (p99, error rate, consumer lag, queue depth), not on CPU. SLO + error budget; page only on burn rate.
- Control label cardinality: no user ids, request ids or raw URLs in metric labels — traces/logs carry those.
- Correlation: one trace should span gateway → service → Postgres/Kafka → consumer.

## Load testing and failure drills

- k6 with `ramping-arrival-rate` (open model) for target rps; average latency is useless — report p95/p99 and error rate.
- Soak test (1–2 h) for leaks: goroutine count, heap, connections, file descriptors, consumer lag stable.
- Test with production-like data volume (row counts, partitions, message sizes) — empty-table performance lies.
- Failure drills during load: kill one pod, stop the broker for 60 s, fail over Postgres, add 200 ms latency to one dependency. Verify: no cascade, lag recovers, no data loss (dedupe holds), alerts fire.
- Record results against the SLO; if p99 is flat but the queue grows, you are shedding nothing and will fall over later.

## Pitfalls

- Retry inside retry inside retry (HTTP client + resilience handler + queue redelivery) = retry amplification.
- Sync chains of 4–5 services in one request path: latency adds up, availability multiplies (0.999^5 ≈ 0.995). Push to async where the user does not need the answer now.
- Shared database between services is a distributed monolith — split by ownership before scaling.
- Unbounded fan-out (`for each id: GET`) — use a batch endpoint, `IN`-style bulk query, or a concurrency-bounded worker pool.
- Using Kafka as a work queue with `max.poll.interval` shorter than handler time → endless rebalances; long work goes to a separate worker/retry topic.
- Cache without stampede protection collapses on expiry of a hot key.
- Timeouts that differ per hop and are not propagated make every retry start from zero budget.

## Verification

- A failure drill shows bounded error rates (circuit breaker opens), no cascading 5xx, and recovery within the SLO window without manual intervention.
- Consumer lag returns to ~0 after the dependency recovers; replay from the log rebuilds the read model materially identically.
- Load test at 1.5× target rps: p99 within SLO or load shedding kicks in (429/503) instead of unbounded latency growth.
- Trace shows every hop with its span; dashboards show RED per service and lag per consumer group.

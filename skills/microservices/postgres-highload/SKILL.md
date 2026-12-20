---
name: postgres-highload
description: "Use when designing or tuning Postgres at high load."
version: 1.0.0
author: Hermes Agent
license: MIT
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [postgres, postgresql, sql, indexing, partitioning, pooler, highload, outbox]
    related_skills: [local-docker-stacks, dotnet-microservices, go-microservices, highload-patterns]
---

# Postgres for high-load services

Schema, query and connection decisions that decide whether Postgres holds at 10k rps. SQL below was
executed against PostgreSQL 19.0 (official Docker image). Postgres 18+ note: the image stores data in
`/var/lib/postgresql/<major>/docker`; see `local-docker-stacks`.

## When to Use

- New table / index / partition design for a service expected to grow
- A query is slow, a table is bloated, connections are exhausted, workers fight over rows
- Planning outbox/CDC or read replicas
- Don't use for: driver-level API usage (see the C#/Go skills), ClickHouse analytics (`clickhouse-analytics`)

## Connection budget first

Stock image defaults: `max_connections=100`, `shared_buffers=128MB`, `wal_level=replica`.

- `pods × pool_max ≤ max_connections − 10` (superuser reserved). Five C# replicas with Npgsql `MaxPoolSize=50` already blow past it.
- PgBouncer in **transaction** pooling mode multiplies capacity, but server-side prepared statements must be disabled/named-statement-free (they bind to a backend connection). Session mode keeps them.
- A few long transactions hurt more than many short ones: every pool slot is held until COMMIT.

## Indexing decision table

| Query shape | Index |
|---|---|
| equality on tenant/owner + time range | btree `(tenant_id, created_at DESC)` |
| range on a monotonically growing column (time), huge tables | `USING BRIN (created_at)` — tiny, good with append-only + vacuum |
| filter on a rare flag (`status='pending'`) | partial: `(id) WHERE status='pending'` |
| avoid heap fetch for a covering column | `(tenant_id) INCLUDE (id)` |
| `@>`, `?`, `jsonb_path_ops` containment, arrays, full text | `GIN` (jsonb_path_ops is smaller/faster than default jsonb_ops) |
| geom/range/nearest | `GiST` |
| dedupe on natural key | `UNIQUE` constraint, not an application check |

All of these parse and run on 19.0 (verified). Every index costs write throughput and vacuum work —
one per actual query pattern, proven by `EXPLAIN`.

```sql
CREATE INDEX demo_events_brin       ON demo_events USING BRIN (created_at);
CREATE INDEX demo_events_tenant_inc ON demo_events (tenant_id) INCLUDE (id);
CREATE INDEX demo_events_payload_gin ON demo_events USING GIN (payload jsonb_path_ops);
```

Read a plan with real buffer numbers; look for `Seq Scan` on big tables, `rows=` off by 100×
(stale stats → `ANALYZE`), and `Buffers: shared read=` (cache miss):

```sql
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT * FROM demo_events WHERE tenant_id = 1 AND created_at >= '2026-12-10';
```

## Partitioning (verified on 19.0)

Partition when a table exceeds ~50–100M rows or you need instant drop of old data.

```sql
CREATE TABLE demo_events (
  tenant_id bigint NOT NULL, id bigint NOT NULL, created_at timestamptz NOT NULL,
  payload jsonb NOT NULL,
  PRIMARY KEY (tenant_id, created_at, id)          -- partition key must be in the PK
) PARTITION BY RANGE (created_at);

CREATE TABLE demo_events_2026_12 PARTITION OF demo_events
  FOR VALUES FROM ('2026-12-01') TO ('2027-01-01');
```

- The planner pruned to a single partition in the verified plan (`Bitmap Heap Scan on demo_events_2026_12`).
- Queries must include the partition key or every partition is scanned.
- Old data: `DETACH PARTITION` + drop, not `DELETE`.
- Stock Postgres has no `pg_partman`/`pg_cron` (checked: only `pg_stat_statements` 1.13 available in the image) — create partitions in a migration or app job.

## Worker queue: SKIP LOCKED (verified)

```sql
BEGIN;
SELECT id FROM jobs WHERE state='new' ORDER BY id FOR UPDATE SKIP LOCKED LIMIT 2;
-- handle, then UPDATE jobs SET state='done' WHERE id = ANY($1)
COMMIT;
```

Many workers can poll the same table without blocking each other; keep the transaction short.
`FOR UPDATE` without SKIP LOCKED serialises all workers behind the first row.

## Bulk writes

- Array parameter (Dapper / Npgsql / pgx all support it): `INSERT INTO jobs (payload) SELECT * FROM unnest($1::jsonb[])` — one round trip for N rows (verified).
- Large imports: `COPY … FROM STDIN` (binary or CSV) is an order of magnitude faster than INSERT.
- Batch 500–5 000 rows per statement; each statement is a transaction and WAL flush.

## Transactions and retries

- Keep transactions under ~100 ms; never hold one across an HTTP call or a Kafka publish.
- `READ COMMITTED` is the default and enough for most services. `SERIALIZABLE` requires a retry loop.
- Retry the whole transaction on SQLSTATE `40001` (serialization_failure) and `40P01` (deadlock_detected); backoff with jitter, max 3–5 attempts.
- Lock rows in a consistent order (e.g. always ascending id) to avoid deadlocks.

## Timeouts — set all three per role/database

```sql
ALTER ROLE app SET statement_timeout = '5s';
ALTER ROLE app SET lock_timeout = '1s';
ALTER ROLE app SET idle_in_transaction_session_timeout = '30s';
```

Without `idle_in_transaction_session_timeout` one crashed worker with an open transaction pins vacuum forever.

## Vacuum, bloat, HOT updates

- `autovacuum_vacuum_scale_factor=0.05` (or per-table `autovacuum_vacuum_scale_factor=0.01`) on big busy tables — the default 0.2 waits for 20% dead tuples.
- High-churn counters: `ALTER TABLE t SET (fillfactor = 80)` to enable HOT updates (no index write) when the changed column is unindexed.
- Long-running transactions/replicas hold `xmin` and block cleanup — watch `pg_stat_activity.backend_xmin`.
- `VACUUM (VERBOSE, ANALYZE) t` for a specific table; `pg_repack` (extension) for bloat rewrite without a lock.

## Monitoring queries (verified)

```sql
-- who is doing what, longest transactions first
SELECT pid, state, now() - xact_start AS xact_age, left(query, 60)
FROM pg_stat_activity WHERE datname = 'app' AND state <> 'idle'
ORDER BY xact_age DESC NULLS LAST LIMIT 10;

-- dead tuples / autovacuum recency
SELECT relname, n_live_tup, n_dead_tup, last_autovacuum
FROM pg_stat_user_tables ORDER BY n_dead_tup DESC LIMIT 10;

-- cache hit ratio (want > 0.99 for OLTP)
SELECT sum(blks_hit) / nullif(sum(blks_hit + blks_read), 0) AS hit_ratio FROM pg_stat_database;
```

Enable `pg_stat_statements` (`shared_preload_libraries='pg_stat_statements'`, restart) and read it by `total_exec_time DESC` to find the real top queries — it is available in the image (1.13) but not preloaded.

## Change data capture / outbox

- Outbox table + poller is the default (see C# and Go skills).
- Logical replication (`pgoutput`, Debezium, ClickPipes) needs `wal_level=logical` — a restart-level setting. The stock image runs `wal_level=replica` (verified), so set it at compose/parameter-group level before you build on CDC.
- Read replicas: async replication lag is normal; read-your-writes paths must go to the primary or wait on an LSN.

## Pitfalls

- Row counts in `pg_stat_user_tables` are stale right after a bulk load (verified: `n_live_tup = 0` after inserting 1 000 rows) — `ANALYZE` before trusting them.
- `CREATE INDEX` on a live table blocks writes on that table; use `CREATE INDEX CONCURRENTLY` outside a transaction block.
- `SELECT count(*)` on a 100M-row table is a full scan; keep an approximate counter table updated by triggers/application, or use `pg_class.reltuples`.
- `timestamptz` everywhere (store UTC), never `timestamp` for events.
- JSONB is fine for sparse attributes; do not put fields you filter or join on inside JSONB without a GIN index.
- `IN (…)` with thousands of values becomes a slow index scan — join against `unnest($1::bigint[])`.

## Verification

- The problematic query's `EXPLAIN (ANALYZE, BUFFERS)` shows index use and bounded buffers.
- `pg_stat_activity` shows no long `idle in transaction` rows under load.
- Load test at target QPS: p99 stable, no connection timeouts (`pool exhausted` errors at the driver), `n_dead_tup` stays low.

---
name: clickhouse-analytics
description: "Use when designing ClickHouse tables and analytics queries."
version: 1.0.0
author: Hermes Agent
license: MIT
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [clickhouse, analytics, olap, mergetree, materialized-views, highload]
    related_skills: [local-docker-stacks, kafka-messaging, postgres-highload, highload-patterns]
---

# ClickHouse analytics

Schema, ingestion and query patterns for the analytics store next to Postgres OLTP. DDL below was
executed on ClickHouse 26.11 (official `clickhouse/clickhouse-server` image, user `default` with a password).

## When to Use

- Designing event/analytics tables, materialized views, TTL or ingestion pipelines
- A ClickHouse query is slow, parts are exploding, or merges lag behind inserts
- Deciding what belongs in ClickHouse vs Postgres
- Don't use for: transactional workloads (Postgres — `postgres-highload`), local server setup (`local-docker-stacks`)

## What belongs here

Append-only events, logs, metrics, wide fact tables for aggregation. **Not** here: rows you update/delete
one-by-one, unique constraints, transactions. Postgres is the system of record; ClickHouse is a derived,
rebuildable analytics store fed from Kafka/outbox/CDC.

## Table design (verified)

```sql
CREATE TABLE demo.events_raw
(
    tenant_id UInt64,
    ts        DateTime,
    name      LowCardinality(String),
    value     Float64
)
ENGINE = MergeTree
PARTITION BY toYYYYMM(ts)                 -- month, not day: too many partitions kill merges
ORDER BY (tenant_id, toStartOfHour(ts), name)   -- your hottest filter order
TTL toDateTime(ts) + INTERVAL 90 DAY;
```

- `ORDER BY` is the primary index: put equality columns first (tenant), then the time column. A `ORDER BY (ts)` on a multi-tenant table forces full scans per tenant.
- `LowCardinality(String)` for enum-like columns (2–10k distinct values); don't use it for high-cardinality ids.
- No auto-increment, no random UUID primary key; `ReplacingMergeTree(version)` for upsert semantics, `SummingMergeTree`/`AggregatingMergeTree` for pre-aggregation.
- Integer `tenant_id`/`UInt64` hashes beat long strings in the sort key (memory for the index).
- Wide tables (hundreds of nullable attributes) are fine — columnar, untouched columns are never read.

## Materialized views: pre-aggregate on write (verified)

```sql
CREATE TABLE demo.events_hourly
(
    tenant_id UInt64,
    hour      DateTime,
    cnt       AggregateFunction(count),
    total     AggregateFunction(sum, Float64)
)
ENGINE = AggregatingMergeTree
ORDER BY (tenant_id, hour);

CREATE MATERIALIZED VIEW demo.mv_events_hourly TO demo.events_hourly AS
SELECT tenant_id, toStartOfHour(ts) AS hour, countState() AS cnt, sumState(value) AS total
FROM demo.events_raw
GROUP BY tenant_id, hour;

-- read with -Merge combinators
SELECT tenant_id, hour, countMerge(cnt) AS events, sumMerge(total) AS total
FROM demo.events_hourly GROUP BY tenant_id, hour;
```

Verified: inserting 1 000 rows into `events_raw` made `countMerge` return 1000 and `sumMerge` return 499500
(sum of 0..999) with no extra job. An MV only sees rows inserted **after** it was created (and only through
the table it selects from) — back-fill with a one-off `INSERT INTO … SELECT`.

## Ingestion: batch, always

- One row per INSERT is the anti-pattern (one part per insert → "too many parts"). Batch thousands of rows or use async inserts.
- HTTP + JSONEachRow needs the `query` parameter with the full INSERT — a bare JSON body fails with `Code: 62` (verified):

```bash
curl -s 'http://localhost:8123/?user=default&password=clickhouse&database=demo&async_insert=1&wait_for_async_insert=1&query=INSERT%20INTO%20demo.events_raw%20FORMAT%20JSONEachRow' \
  --data-binary @events.ndjson
```

- `async_insert=1&wait_for_async_insert=1` buffers server-side (default up to 1 s); use `wait_for_async_insert=1` when the producer needs a durability ack, `0` for fire-and-forget.
- At high rates prefer the Kafka table engine (`ENGINE = Kafka`) or the ClickPipes/Kafka connector, writing in big blocks; set `kafka_num_consumers` per topic partitions.
- `insert_deduplication_window` handles producer retries for identical insert blocks; `ReplacingMergeTree(ver)` + query `FINAL` (or `argMax`) handles logical upserts.
- Native protocol from Go: `github.com/ClickHouse/clickhouse-go/v2` v2.53.0; .NET: `ClickHouse.Client`.

## Query rules

- Filter on the sort key columns first; `PREWHERE` on non-key columns you filter heavily (`SELECT … PREWHERE tenant_id = 1`).
- `EXPLAIN indexes = 1 SELECT …` shows whether granules were actually pruned.
- `FINAL` on `ReplacingMergeTree` is correct but reads/merges at query time — for hot paths use `argMax(state, ver)` grouped by id instead, or force optimisation at ingest.
- JOIN the small dimension into the big table, and put the small table on the right (ClickHouse hashes the right side). For huge joins use `join_algorithm = 'partial_merge'`.
- Avoid `SELECT *` on wide tables and `ORDER BY` without `LIMIT`; use `LIMIT n BY key` for top-N per group.
- Mutations (`ALTER TABLE … UPDATE/DELETE`) rewrite whole parts — avoid; use `ALTER TABLE … DELETE WHERE` only for rare GDPR-style purges and `OPTIMIZE … FINAL` off-peak.
- Projections (`ALTER TABLE … ADD PROJECTION`) for a second `ORDER BY` variant instead of a duplicate MV where possible.
- Window functions materialise; prefer `aggregate -State/-Merge` in MVs for dashboards.

## Operations and monitoring (verified)

```sql
-- parts per table: many small parts = ingestion problem
SELECT partition, name, rows, formatReadableSize(bytes_on_disk) AS size, level
FROM system.parts WHERE database = 'demo' AND table = 'events_raw' AND active
ORDER BY bytes_on_disk DESC LIMIT 10;

-- slowest recent queries
SELECT type, query_duration_ms, formatReadableSize(memory_usage) AS mem, left(query, 60) AS q
FROM system.query_log
WHERE event_time > now() - INTERVAL 1 HOUR AND type = 'QueryFinish'
ORDER BY memory_usage DESC LIMIT 10;

-- merges currently behind
SELECT table, count() AS merges, sum(progress) FROM system.merges GROUP BY table;
```

`system.query_log` is enabled by default in the Docker image (verified: rows present after queries).
Per-query memory ceiling: `SETTINGS max_memory_usage = 4000000000` or a profile in `users.xml`.

## Replication and cluster shape

- `ReplicatedMergeTree('/clickhouse/tables/{shard}/events_raw', '{replica}')` + ClickHouse Keeper (or ZooKeeper). Local dev uses plain `MergeTree`.
- Replication is per-shard async; `insert_quorum` + `select_quorum` only if you need write quorum semantics.
- Sharding is application-level (shard key in the table name or a Distributed table over local tables) — plan it before data volume makes it painful.

## Pitfalls

- `Code: 62 Syntax error … failed at position 1 ({)` on HTTP insert = missing `query=INSERT INTO <table> FORMAT JSONEachRow` (verified).
- `OPTIMIZE TABLE … FINAL` on a big table rewrites everything and can take minutes/hours — never in a request path or a tight cron.
- Inserting with `now()` inside a MV's `GROUP BY` buckets by arrival time, not event time; use the event timestamp.
- `DateTime` has second precision and no timezone; use `DateTime64(3, 'UTC')` if you need millis.
- Partitioning by day (`toYYYYMMDD`) creates 365+ partitions/year per table and slows merges — month is the default recommendation.
- Deleting rows by `ALTER TABLE … DELETE` is a mutation (async, expensive) — prefer TTL or a new partition + `DROP PARTITION`.
- Dedup on retries is per insert block, not per row: identical retried batches dedup, two overlapping batches do not.

## Verification

- Insert a batch → row count and MV aggregates match the expected arithmetic (see the 1000 / 499500 check).
- `system.parts` shows few, reasonably sized active parts (not thousands of tiny ones).
- `EXPLAIN indexes = 1` shows `Granules` pruned to a small fraction for your hot query.
- Dashboard/analytics query p95 fits the SLO at production data volume (test on a scaled-down copy with `numbers()`).

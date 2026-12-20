---
name: clickhouse-analytics
description: Model and ingest data in ClickHouse.
version: 1.0.0
license: MIT
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [clickhouse, olap, analytics, kafka]
    related_skills: [kafka-messaging, postgres-db]
---
# ClickHouse

## Procedure
1. Use ClickHouse for analytics/event data, not OLTP. Postgres stays the system of record.
2. Table: `MergeTree` family; `ORDER BY` follows the most common filters (low cardinality first); `PARTITION BY toYYYYMM(ts)` only if partitions stay few.
3. Types: `LowCardinality(String)`, `DateTime64`, avoid `Nullable` where possible; set `TTL` for retention.
4. Ingest in large batches (10k-100k rows) or use async inserts. Never single-row inserts.
5. From Kafka: Kafka engine table + materialized view into a MergeTree table, or ClickHouse Kafka Connect sink.
6. Dedup: `ReplacingMergeTree` is eventual; use `FINAL` sparingly. Pre-aggregate with `AggregatingMergeTree` / materialized views.
7. Clients: C# `ClickHouse.Client`; Go `clickhouse-go/v2` with native batch API.
8. Inspect: `EXPLAIN`, `system.query_log`, `system.parts`.

## Pitfalls
- Too many small parts ("too many parts" error).
- Wrong `ORDER BY` makes full scans.
- `UPDATE`/`DELETE` mutations are heavy; model as inserts.

## Verification
- Run representative queries; check `read_rows` in `system.query_log`.
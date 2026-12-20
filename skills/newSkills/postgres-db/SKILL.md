---
name: postgres-db
description: Work with PostgreSQL from C# and Go safely.
version: 1.0.0
license: MIT
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [postgres, sql, efcore, migrations]
    related_skills: [dotnet-microservices, go-microservices, kafka-messaging]
---
# PostgreSQL

## Procedure
1. Schema changes only through migrations (EF Core Migrations / `goose` / `golang-migrate`). Make them backward compatible: expand, deploy, contract.
2. C#: Npgsql + EF Core (`AsNoTracking()` for reads, Dapper for hot paths). Go: `pgx` + `sqlc`.
3. Always parameterized queries. Never string-concatenate SQL.
4. Check plans: `EXPLAIN (ANALYZE, BUFFERS)`. Index for actual filters/joins; use partial and covering indexes where useful.
5. Transactions short; pick isolation deliberately; use `SELECT ... FOR UPDATE SKIP LOCKED` for queues.
6. Outbox table written in the same transaction as business data; a relay publishes to Kafka.
7. Pooling: bound pool size; consider PgBouncer. Set `statement_timeout`, `idle_in_transaction_session_timeout`.
8. Linux admin: `psql`, `pg_dump -Fc`, `pg_stat_statements`, `pg_stat_activity` for blocked queries.

## Pitfalls
- N+1 queries in EF Core; missing index on FK.
- `CREATE INDEX` without `CONCURRENTLY` on live tables.
- Long transactions blocking vacuum.

## Verification
- Migration applies on empty DB and on a copy of prod schema; tests run against Testcontainers Postgres.
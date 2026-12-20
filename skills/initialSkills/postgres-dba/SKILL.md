---
name: postgres-dba
description: PostgreSQL: queries, schema design, migrations, indexing, EXPLAIN, backup, ops. Use for SQL, psql, pg configs or slow queries.
---

# PostgreSQL

## Safety
- Default to read-only (`SELECT`, `EXPLAIN`). Ask before any DDL/DML on non-local DBs.
- Wrap changes in transactions; show the migration and a rollback.
- Never print passwords; use `PGPASSFILE` or env vars.

## Everyday
- Connect: `psql "host=... dbname=... user=... sslmode=require"`.
- Inspect: `\dt+`, `\d+ table`, `\di+`, `\x`.
- Slow query: `EXPLAIN (ANALYZE, BUFFERS) <query>`; look for seq scans, row-estimate errors, sorts spilling to disk.
- Activity: `SELECT pid,state,wait_event,query FROM pg_stat_activity WHERE state<>'idle';`
- Locks: join `pg_locks` with `pg_stat_activity`; use `pg_blocking_pids(pid)`.
- Top queries: `pg_stat_statements` ordered by `total_exec_time`.

## Design
- Types: `timestamptz`, `uuid`/`bigint identity`, `numeric` for money, `jsonb` sparingly.
- Index FK columns; use partial/covering (`INCLUDE`) indexes; `CREATE INDEX CONCURRENTLY` in prod.
- Migrations: backwards-compatible (add column -> backfill -> switch -> drop).

## Ops
- Backup: `pg_dump -Fc db > db.dump`; restore `pg_restore -d db db.dump`; PITR via WAL archiving.
- Maintenance: check autovacuum, bloat, `VACUUM (ANALYZE)`.
- From C#: Npgsql with parameterized queries; from Go: `pgx`/`pgxpool`.

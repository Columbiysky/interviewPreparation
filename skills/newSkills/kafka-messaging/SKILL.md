---
name: kafka-messaging
description: Produce and consume Apache Kafka events reliably.
version: 1.0.0
license: MIT
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [kafka, events, outbox, csharp, golang]
    related_skills: [postgres-db, clickhouse-analytics, dotnet-microservices]
---
# Apache Kafka

## Procedure
1. Topic design: name `<domain>.<entity>.<event>.v1`; partition key = aggregate ID (ordering per key); set retention and `min.insync.replicas=2` with replication factor 3.
2. Producer: `acks=all`, `enable.idempotence=true`, `linger.ms` + batching, compression (`zstd`/`lz4`). C#: `Confluent.Kafka`. Go: `franz-go`.
3. Schema: Avro/Protobuf with Schema Registry; only backward-compatible changes.
4. Consumer: disable auto-commit; commit offsets after processing; handle rebalances; process idempotently (dedupe by event ID).
5. Failures: bounded retries, then a dead-letter topic with error headers. Never block a partition forever.
6. Write path: transactional outbox from Postgres; do not dual-write.
7. Monitor consumer lag, rebalance rate, producer error rate.
8. Local dev: docker compose with a single KRaft broker; inspect with `kcat`/`kafka-ui`.

## Pitfalls
- Hot partitions from low-cardinality keys.
- Slow handler exceeds `max.poll.interval.ms` and triggers rebalance loops.
- Exactly-once is only guaranteed within Kafka transactions; side effects need idempotency.

## Verification
- Produce, consume, kill the consumer mid-batch, and confirm no loss and no duplicate side effects.
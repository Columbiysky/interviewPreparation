---
name: kafka-messaging
description: "Use when designing Kafka topics, producers, or consumers."
version: 1.0.0
author: Hermes Agent
license: MIT
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [kafka, messaging, events, partitioning, consumer-groups, outbox, highload]
    related_skills: [local-docker-stacks, dotnet-microservices, go-microservices, highload-patterns]
---

# Kafka messaging for high-load services

Topic, producer and consumer rules for Kafka 4.x (KRaft only, no ZooKeeper). CLI recipes verified against
the `apache/kafka` latest image (broker 4.3) with the compose stack in `local-docker-stacks`.

## When to Use

- Designing a topic/partition/key scheme or reviewing event flows between services
- Producer or consumer configuration questions (acks, idempotence, commits, rebalances)
- Lag is growing, messages are lost/duplicated/reordered, or consumers keep rebalancing
- Don't use for: driver code specifics (`dotnet-microservices`, `go-microservices`), local broker setup (`local-docker-stacks`)

## Topic design

| Decision | Rule |
|---|---|
| Partitions | Start at 6–12 per topic for highload; partitions = max consumer parallelism. You can add, never remove without recreating. |
| Key | The aggregate id (`order_id`, `user_id`) so one aggregate's events stay ordered. Unkeyed = round-robin = no ordering. |
| Number of topics | One topic per event stream, many event types per topic by `event_type` header/field, or one per type if consumers need isolation. |
| Retention | Time-based (`retention.ms`), default 7 days; unlimited only for compacted state topics. |
| Cleanup | `delete` for events; `compact` (or `compact,delete`) for state snapshots / CDC tables. |
| Size | Keep records < 1 MB (`max.message.bytes` default ~1 MB); references for blobs. |
| Naming | `domain.entity.event` (`orders.order.created`), versioned in the schema, not the topic name. |

Create with explicit configs (verified):

```bash
docker exec interview-kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 \
  --create --if-not-exists --topic orders --partitions 6 --replication-factor 1 \
  --config retention.ms=604800000 --config min.insync.replicas=1
docker exec interview-kafka /opt/kafka/bin/kafka-configs.sh --bootstrap-server localhost:9092 \
  --describe --entity-type topics --entity-name orders
```

## Producer: durability without losing throughput

```csharp
// C# (Confluent.Kafka 2.16)
new ProducerConfig { BootstrapServers = "127.0.0.1:29092", Acks = Acks.All,
    EnableIdempotence = true, CompressionType = CompressionType.Lz4, LingerMs = 5 }
```

```go
// Go (franz-go v1.22) — idempotence is ON by default
kgo.NewClient(kgo.SeedBrokers("127.0.0.1:29092"), kgo.RequiredAcks(kgo.AllISRAcks()),
    kgo.ProducerBatchCompression(kgo.Lz4Compression()), kgo.RecordPartitioner(kgo.StickyKeyPartitioner(nil)))
```

- `acks=all` + idempotent producer = no duplicates from retries, no lost acks. With replication factor 3 also set `min.insync.replicas=2`; on the single-broker dev stack RF=1 and `min.insync.replicas=1` (verified).
- `LingerMs` 5–20 + compression (lz4/zstd) is what makes high throughput cheap. `linger.ms=0` = one batch per record.
- A producer is a singleton; batch publish on one instance, and `Flush()` before shutdown for fire-and-forget callbacks.
- Key → partition via murmur2; changing partition count remaps keys, so ordering holds only per partition.

## Consumer groups

- Parallelism ceiling = partitions. 12 partitions → max 12 active consumers in a group; extra pods sit idle.
- Rebalance storms come from long processing between polls: keep `max.poll.interval.ms` (default 300 s) above your worst batch time, or process in a bounded worker pool and poll on the main loop.
- At-least-once is the practical default: commit the offset **after** handling succeeds, make handlers idempotent on a stable `event_id` (dedupe table / upsert / Redis SETNX with TTL).
- Don't commit per message in a tight loop — batch commits every N records or T ms.
- `auto.offset.reset=earliest` for new groups that must replay; `latest` for live-only feeds. It only applies when the group has no committed offset.
- Scale consumers before you scale partitions; if lag persists with idle consumers, partitions are the bottleneck.

## Failure handling

- Retry topic pattern: `orders` → `orders.retry.1m` → `orders.retry.10m` → `orders.dlq`, with a `x-retry-count` header and a max attempt count. Do not busy-retry in the consumer thread.
- DLQ records must carry the original key/partition/offset headers so they can be replayed.
- Poison messages: catch deserialization errors, send to DLQ, commit, move on — otherwise the partition is stuck forever.
- Outbox pattern is how DB writes become Kafka events without a dual-write window (same transaction, poller with `FOR UPDATE SKIP LOCKED`, then produce).

## Exactly-once: know its limits

Kafka transactions (`transactional.id`, `enable.idempotence`) give exactly-once **inside Kafka**
(consume-transform-produce). They cannot make your Postgres write and your Kafka send atomic —
that is what the outbox and idempotent consumers are for. Don't pay for EOS unless you also handle the DB side.

## Schema and contracts

- Protobuf or Avro + a schema registry (Apicurio/Karaf/Confluent) for cross-team events; JSON Schema for small internal ones.
- Backward compatibility rules: add optional fields with defaults, never remove/rename/retype a field; new event version = new type name (`OrderCreatedV2`), old consumers keep working.
- Put `event_id`, `event_type`, `occurred_at`, `tenant_id`, `traceparent` in headers/envelope — not only inside the payload.

## Operations: verified CLI recipes

```bash
KB=/opt/kafka/bin
# produce keyed records (Kafka 4.x: --reader-property, not --property which is deprecated)
printf 'k1:v1\nk2:v2\n' | docker exec -i interview-kafka $KB/kafka-console-producer.sh \
  --bootstrap-server localhost:9092 --topic orders --reader-property parse.key=true --reader-property key.separator=:
# consume in a group (commits offsets)
docker exec interview-kafka $KB/kafka-console-consumer.sh --bootstrap-server localhost:9092 \
  --topic orders --group g1 --from-beginning --max-messages 3 --timeout-ms 15000
# lag per partition: CURRENT-OFFSET / LOG-END-OFFSET / LAG
docker exec interview-kafka $KB/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group g1
# end offsets per partition
docker exec interview-kafka $KB/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic orders --time -1
# reset a group to the beginning (stop consumers first)
docker exec interview-kafka $KB/kafka-consumer-groups.sh --bootstrap-server localhost:9092 \
  --group g1 --topic orders --reset-offsets --to-earliest --execute
```

Other tools present in the image: `kafka-delete-records.sh`, `kafka-leader-election.sh`,
`kafka-reassign-partitions.sh`, `kafka-dump-log.sh`, `kafka-verifiable-producer.sh`.

Alert on **consumer lag** (`kafka_consumergroup_lag` via Burrow/kafka-exporter or your own probe from `--describe`),
not on broker CPU. Also watch under-replicated partitions and disk usage per log dir.

## Pitfalls

- Dev stacks run a single broker → every topic must be created with `replication-factor 1` and internal topics need `KAFKA_OFFSETS_TOPIC_REPLICATION_FACTOR=1`, else consumer groups never work.
- Advertised listeners: containers use `kafka:9092`, host tools `localhost:29092`. A wrong advertised address connects then hangs at metadata fetch.
- `localhost` on Windows may hit `::1` first (librdkafka logs a failed connect then falls back) — use `127.0.0.1`.
- Console producer `--property` is deprecated in Kafka 4.x (prints a warning); use `--reader-property`.
- `--reset-offsets` fails while the group has active members: stop consumers first.
- A consumer that catches an exception, logs it and does NOT commit will re-read the same record forever after restart — decide explicitly: retry topic or skip.
- Deleting a topic does not delete consumer group offsets instantly; `--delete-offsets` for a clean slate.

## Verification

- Produce → consume round trip returns the records with the expected keys and partitions.
- `--describe --group <g>` shows LAG 0 after handling.
- Producer config confirmed: `Acks.All`/`RequiredAcks(AllISRAcks())` + idempotence enabled; consumer commits only after success.

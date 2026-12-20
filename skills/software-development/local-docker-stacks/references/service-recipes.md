# Local stack service recipes

Verified blocks and probe commands. Container names assume the compose file in
`templates/compose-stack.yml` (`interview-postgres`, `interview-kafka`, `interview-redis`,
`interview-kafka-ui`, `interview-redisinsight`).

## Postgres

- `POSTGRES_USER` / `POSTGRES_PASSWORD` / `POSTGRES_DB` are honored on first init only.
- Mount `postgres_data:/var/lib/postgresql` (parent). 18+ stores data in `/var/lib/postgresql/<major>/docker`.
- Probe the protocol, not the port:

```bash
docker exec interview-postgres psql -U postgres -d interview -tAc "select version();"
docker exec interview-postgres bash -c 'echo $PGDATA'   # confirms which dir the volume must cover
```

## Kafka (apache/kafka, KRaft)

Listener topology that works for host and in-network clients at the same time:

| Variable | Value |
|---|---|
| `KAFKA_LISTENERS` | `PLAINTEXT://:9092,CONTROLLER://:9093,PLAINTEXT_HOST://:29092` |
| `KAFKA_ADVERTISED_LISTENERS` | `PLAINTEXT://kafka:9092,PLAINTEXT_HOST://localhost:29092` |
| `KAFKA_LISTENER_SECURITY_PROTOCOL_MAP` | `CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT,PLAINTEXT_HOST:PLAINTEXT` |
| `KAFKA_CONTROLLER_LISTENER_NAMES` | `CONTROLLER` |
| `KAFKA_CONTROLLER_QUORUM_VOTERS` | `1@kafka:9093` |
| `KAFKA_INTER_BROKER_LISTENER_NAME` | `PLAINTEXT` |
| `KAFKA_PROCESS_ROLES` | `broker,controller` |
| `CLUSTER_ID` | any 22-char base64-ish UUID, e.g. `MkU3OEVBNTcwNTJENDM2Qk` |

Single-broker musts: `KAFKA_OFFSETS_TOPIC_REPLICATION_FACTOR=1`,
`KAFKA_TRANSACTION_STATE_LOG_REPLICATION_FACTOR=1`, `KAFKA_TRANSACTION_STATE_LOG_MIN_ISR=1`,
`KAFKA_DEFAULT_REPLICATION_FACTOR=1`, `KAFKA_GROUP_INITIAL_REBALANCE_DELAY_MS=0`.
Optionally `KAFKA_NUM_PARTITIONS=3`, `KAFKA_AUTO_CREATE_TOPICS_ENABLE=true`.

CLI lives at `/opt/kafka/bin/`; the data volume is `/var/lib/kafka/data`.

```bash
docker exec interview-kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 \
  --create --topic smoke-test --partitions 1 --replication-factor 1
docker exec interview-kafka bash -c 'echo hello | /opt/kafka/bin/kafka-console-producer.sh \
  --bootstrap-server localhost:9092 --topic smoke-test'
docker exec interview-kafka /opt/kafka/bin/kafka-console-consumer.sh \
  --bootstrap-server localhost:9092 --topic smoke-test --from-beginning --max-messages 1 --timeout-ms 15000
```

Healthcheck: `/opt/kafka/bin/kafka-broker-api-versions.sh --bootstrap-server 127.0.0.1:9092 >/dev/null 2>&1`
(this is a JVM client, so `localhost` works here — but prefer `127.0.0.1` for consistency with
the other probes).

## Redis

```yaml
command: [redis-server, --requirepass, ${REDIS_PASSWORD:-redis}, --appendonly, yes]
```

Healthcheck needs the password and quiet output:
`redis-cli --no-auth-warning -a "$$REDIS_PASSWORD" ping | grep -q PONG`
(`$$` escapes compose interpolation so the container's shell expands it).

```bash
docker exec interview-redis redis-cli --no-auth-warning -a redis ping   # -> PONG
docker exec interview-redis redis-cli ping                            # -> (error) NOAUTH
```

The second command is the useful one: a stack that answers PONG without a password has not got
`requirepass` applied.

## kafka-ui (kafbat)

```yaml
image: kafbat/kafka-ui:latest   # maintainer fork of the archived provectuslabs/kafka-ui
environment:
  KAFKA_CLUSTERS_0_NAME: local
  KAFKA_CLUSTERS_0_BOOTSTRAPSERVERS: kafka:9092
  DYNAMIC_CONFIG_ENABLED: "true"
ports: ["8080:8080"]
```

Verify the cluster is actually ONLINE rather than rendering an empty shell:

```bash
curl -s http://localhost:8080/api/clusters   # status ONLINE, controller KRAFT, brokerCount 1
curl -s http://localhost:8080/actuator/health
```

## RedisInsight (redis/redisinsight 3.x)

```yaml
environment:
  RI_ACCEPT_TERMS_AND_CONDITIONS: "true"   # required, else pre-setup discovery never runs
  RI_REDIS_HOST: redis
  RI_REDIS_PORT: "6379"
  RI_REDIS_ALIAS: local-redis
  RI_REDIS_PASSWORD: ${REDIS_PASSWORD:-redis}
volumes: [redisinsight_data:/data]
```

The database id comes from the env suffix: `RI_REDIS_HOST` → id `0`, `RI_REDIS_HOST_1` → id `1`,
so several connections can be preset (each with its own `_PORT`, `_ALIAS`, `_USERNAME`,
`_PASSWORD`, `_TLS`, `_DB`).

Discovery runs on the first settings/databases call, so a fresh container needs one request
before the list populates:

```bash
curl -s http://localhost:5540/api/databases        # -> [{"name":"local-redis","host":"redis",...}]
curl -s http://localhost:5540/api/health           # -> {"status":"up"}
```

Source of truth is `/data/redisinsight.db` (SQLite). `docker cp` it out and read the
`database_instance` table — 0 rows means discovery was skipped (usually the EULA gate), not that
the env names are wrong.

RedisInsight 3 is IPv4-only; probes must use `127.0.0.1` (busybox `wget localhost` hits `::1`).
Ignorable startup noise: `KeytarEncryptionStrategy | Failed to initialize keytar module
(libsecret-1.so.0)` — it falls back to file-based key encryption.

## ClickHouse + CH-UI

```yaml
clickhouse:
  image: clickhouse/clickhouse-server:latest
  environment:
    CLICKHOUSE_USER: default
    CLICKHOUSE_PASSWORD: clickhouse     # sets the default user's password, not a new user
    CLICKHOUSE_DB: demo
    CLICKHOUSE_DEFAULT_ACCESS_MANAGEMENT: "1"
  ports: ["8123:8123", "9000:9000"]     # 8123 HTTP, 9000 native
  volumes: [clickhouse_data:/var/lib/clickhouse, clickhouse_logs:/var/log/clickhouse-server]
  ulimits: { nofile: { soft: 262144, hard: 262144 } }
  healthcheck:
    test: ["CMD-SHELL", "clickhouse-client --user \"$$CLICKHOUSE_USER\" --password \"$$CLICKHOUSE_PASSWORD\" --query 'SELECT 1' >/dev/null 2>&1"]
```

The image ships `clickhouse`, `clickhouse-client` and `wget` (no curl). Probe both the protocol
and the password:

```bash
curl -s 'http://localhost:8123/?user=default&password=clickhouse' --data-binary 'SELECT version()'
curl -s -o /dev/null -w '%{http_code}\n' 'http://localhost:8123/' --data-binary 'SELECT 1'   # 401 => password enforced
docker exec interview-clickhouse clickhouse-client --user default --password clickhouse --query 'SELECT count() FROM demo.events'
```

Built-in Play UI needs no container at all: `http://localhost:8123/play` (returns 200 HTML).

CH-UI (the good ClickHouse web UI as of 2026):

```yaml
ch-ui:
  image: ghcr.io/caioricciuti/ch-ui:latest
  environment:
    CLICKHOUSE_URL: http://clickhouse:8123
    CONNECTION_NAME: local-clickhouse
    PORT: "3488"
  ports: ["3488:3488"]
  volumes: [ch_ui_data:/app/data]
  depends_on: { clickhouse: { condition: service_healthy } }
```

It has no env vars for ClickHouse credentials on purpose: **the UI login is the ClickHouse login**
(the request body goes straight to ClickHouse). So a password on ClickHouse is not a blocker, and
you can prove the whole path without a browser:

```bash
curl -s http://localhost:3488/health                     # {"service":"ch-ui","status":"ok"}
curl -s -X POST http://localhost:3488/api/auth/login -H 'Content-Type: application/json' \
  -d '{"username":"default","password":"clickhouse"}'   # clickhouse_version + connection.online=true
# wrong password -> 401
```

The image ships its own HEALTHCHECK (`wget http://127.0.0.1:3488/health`), so it reports
`(healthy)` without an override. Tabix has no maintained image on Docker Hub any more (only
zero-star community mirrors), so do not reach for `tabix/clickhouse`.

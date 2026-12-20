#!/usr/bin/env bash
# Smoke-test a running local stack: postgres + kafka + redis (+ optional UIs).
# Usage: ./verify-stack.sh   (override container names / credentials via env)
set -uo pipefail

PG=${PG_CONTAINER:-interview-postgres}
KAFKA=${KAFKA_CONTAINER:-interview-kafka}
REDIS=${REDIS_CONTAINER:-interview-redis}
PG_USER=${POSTGRES_USER:-postgres}
PG_DB=${POSTGRES_DB:-interview}
REDIS_PASS=${REDIS_PASSWORD:-redis}
TOPIC=${TOPIC:-smoke-test}
fails=0

ok()   { printf '  PASS  %s\n' "$1"; }
bad()  { printf '  FAIL  %s\n' "$1"; fails=$((fails+1)); }
sect() { printf '\n== %s\n' "$1"; }

sect "container status"
docker ps --format '  {{.Names}}\t{{.Status}}\t{{.Ports}}' | grep -E "$PG|$KAFKA|$REDIS" || true

sect "postgres"
if out=$(docker exec "$PG" psql -U "$PG_USER" -d "$PG_DB" -tAc 'select version();' 2>&1); then
  ok "psql: ${out%% on *}"
else
  bad "psql did not answer: $out"
fi
docker exec "$PG" bash -c 'echo "  PGDATA=$PGDATA"' 2>/dev/null || true

sect "redis"
if [ "$(docker exec "$REDIS" redis-cli --no-auth-warning -a "$REDIS_PASS" ping 2>&1)" = "PONG" ]; then
  ok "authenticated PING -> PONG"
else
  bad "authenticated PING failed"
fi
# The useful check: auth must actually be enforced.
if docker exec "$REDIS" redis-cli ping 2>&1 | grep -q NOAUTH; then
  ok "unauthenticated PING rejected (requirepass enforced)"
else
  bad "no password required - requirepass is NOT applied"
fi

sect "kafka"
if docker exec "$KAFKA" /opt/kafka/bin/kafka-topics.sh --bootstrap-server 127.0.0.1:9092 \
     --create --topic "$TOPIC" --partitions 1 --replication-factor 1 2>&1 \
     | grep -qE 'Created topic|already exists'; then
  ok "topic $TOPIC available"
else
  bad "could not create topic $TOPIC"
fi
docker exec "$KAFKA" bash -c "echo hello-proof | /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server 127.0.0.1:9092 --topic $TOPIC" >/dev/null 2>&1
if docker exec "$KAFKA" /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server 127.0.0.1:9092 \
     --topic "$TOPIC" --from-beginning --max-messages 1 --timeout-ms 15000 2>/dev/null | grep -q hello-proof; then
  ok "produce/consume round trip"
else
  bad "produce/consume round trip failed"
fi

sect "UIs (skip if not part of the stack)"
if [ "$(curl -s -o /dev/null -w '%{http_code}' http://localhost:8080/)" = "200" ]; then
  ok "kafka-ui page 200"
  if curl -s http://localhost:8080/api/clusters | grep -q '"status":"ONLINE"'; then
    ok "cluster ONLINE"
  else
    bad "cluster not ONLINE in kafka-ui"
  fi
fi
if [ "$(curl -s -o /dev/null -w '%{http_code}' http://localhost:5540/)" = "200" ]; then
  ok "redisinsight page 200"
  if curl -s http://localhost:5540/api/databases | grep -q 'redis'; then
    ok "preloaded redis connection present"
  else
    bad "no preloaded database (EULA gate? set RI_ACCEPT_TERMS_AND_CONDITIONS=true)"
  fi
fi

printf '\n%s\n' "$([ $fails -eq 0 ] && echo 'ALL CHECKS PASSED' || echo "$fails CHECK(S) FAILED")"
[ $fails -eq 0 ]

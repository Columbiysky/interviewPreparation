---
name: local-docker-stacks
description: "Use when standing up or auditing Docker Compose stacks."
version: 1.0.0
author: Hermes Agent
license: MIT
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [docker, docker-compose, local-dev, dev-stack, postgres, kafka, redis, kafka-ui, redisinsight, healthcheck, proof-of-concept]
    related_skills: [kafka-messaging, clickhouse-analytics, postgres-highload, dotnet-microservices, go-microservices]
---

# Local Docker Compose stacks

## When to Use

Use when the user asks for a local multi-service stack: "docker compose that runs postgres, kafka and redis", a db/broker/cache trio for an interview demo or a "proof of skills" repo, a sandbox for an app to talk to real services, or a web UI bolted onto either (Kafka UI, RedisInsight, pgAdmin). Also load it when an existing compose stack comes up unhealthy, a container sits at `(health: starting)`, or a UI loads but shows nothing.

The deliverable is a compose file that runs on their machine and is verified against real clients — not plausible YAML that has never been up.

Scope: single-host, dev-grade. This skill is NOT for production hardening (TLS, secret managers, multi-host quorum, backups). When the user says "it will never be production" or "just proof-of-skills", trivial credentials and single-node topologies are the correct answer, not a compromise to apologize for.

The skill also covers **auditing edits to an existing stack** — when the user says "validate git changes" or asks to fix a diff touching compose, env, or nginx files in a deployment repo. Use the "Auditing a config diff" procedure below; the production-hardening exclusion applies to stacks you build from scratch, not to reading and validating an existing deployment diff.

## Procedure

1. **Inspect the machine before writing any YAML.** You need the engine version, the compose version, and what already owns the conventional ports:

   ```bash
   docker --version; docker compose version
   docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
   ```

   A port that is already bound (another project's postgres on 5432 is the usual one) fails the whole `up`; knowing it up front lets you offer the override before they hit the error.

2. **Check what `latest` actually resolves to.** Tags drift, and a fresh major can change on-disk layout or defaults:

   ```bash
   curl -s "https://hub.docker.com/v2/repositories/library/postgres/tags?page_size=5&ordering=last_updated" \
     | python3 -c "import sys,json;print([t['name'] for t in json.load(sys.stdin)['results']])"
   ```

   Same for `apache/kafka`, `redis/redisinsight`, and any UI image — it also confirms the image name still exists and has not moved (archived projects hand off to forks).

3. **Write the file** from `templates/compose-stack.yml` (verified five-service version). Keep these invariants:
   - every credential and port as `${VAR:-default}` so the stack is reconfigurable without editing YAML;
   - a header comment listing every endpoint in both forms — `localhost:<hostport>` from the machine, `service:port` from other containers — because that distinction is where containers break;
   - named volumes plus `restart: unless-stopped`;
   - one healthcheck per service that exercises the protocol, not process liveness (see pitfalls).

4. **Validate, then run:** `docker compose config -q` (catches interpolation and schema errors in a second), then `docker compose up -d` in its own call — runners that guard long-lived processes reject `up` chained with other commands.

5. **Verify with real clients.** `Up` is not `working`. Run `scripts/verify-stack.sh` (or the per-service commands in `references/service-recipes.md`): `psql select version()`, `redis-cli PING` **plus an unauthenticated PING that must fail** (the only proof the password is enforced), and a kafka create-topic → produce → consume round trip.

6. **Verify UIs in a browser, not with `curl`.** A 200 on `/` proves the HTTP server answers; only a rendered page proves the SPA boots and the service behind it is reachable. Use `browser_exec`: open the URL, read `document.title` and `document.body.innerText`, and click into the actual data (e.g. open the preloaded Redis connection and confirm it lands on `/0/browser`), so you can report what it displays rather than that it loaded.

7. **Report the state you left behind**: which ports are actually published (overrides included) and the exact command to stop it (`docker compose down -v` wipes volumes). Never leave a stack running on non-default ports without saying so.

## Auditing a config diff (compose / env / nginx)

The deliverable of "validate my git changes" is a list of concrete defects with `file:line` and the tool error that proves each one — then, if asked, the fixed files re-validated. Read the whole config set, not one file: compose and reverse-proxy config are one system and the bugs are in the seams.

1. **Read the real diff first.** `git status --porcelain=v1`, `git diff --stat`, `git diff`. A tracked file showing ` M` with an empty `git diff` is an mtime/stat-only touch — prove it with `git hash-object <path>` vs `git rev-parse HEAD:<path>` and report it as unchanged instead of guessing at content.
2. **Validate compose client-side, from the compose file's directory:** `docker compose config -q; echo exit=$?`. This needs no running Docker daemon — the engine can be stopped and it still catches interpolation, schema, and missing-file errors. `env_file` and `./` bind-mount paths resolve relative to the compose file, so a compose at the repo root referencing env files that live in subdirs (`fluxer/fluxer.env`) fails here; the fix is to write the subdir path (`env_file: fluxer/fluxer.env`).
3. **When an env-file error masks the rest of the config**, copy the compose file plus the env file into `$TMPDIR`, fix only the env path there, and re-run `docker compose config -q`. Exit 0 proves the path was the sole compose-level defect; then render `docker compose config` and grep the edited service to confirm the env values and the published/target port mapping.
4. **Look for duplicate definitions of the same service across compose files.** Two compose files can both define service `X`; a named volume with an explicit global name (`volumes: { x: { name: x } }`) is the same volume from every project, and host ports bind machine-wide. Running both stacks then fails on `port is already allocated` or leaves two instances mutating one data volume. The redundant file/block should be deleted so the root compose is the single source of truth.
5. **Cross-check the proxy against the app's own settings.** Compare the nginx `proxy_pass` target with the app's listen port under its configured mode (an app switched to reverse-proxy mode usually moves off 80/443 onto a plain-HTTP port), check timeouts / body-size limits / buffering for WebSocket and upload workloads, and check the app's public-port variable against the host port actually published. See `references/nginx-reverse-proxy.md`.
6. **Re-verify after editing**: `docker compose config -q` exits 0; the rendered service shows the intended env and ports; nginx file has balanced braces and every variable referenced is defined (a short Python count works when `nginx -t` is unavailable); then tell the user what could not be checked locally (cert SAN coverage, DNS, live reload) so they run `nginx -t` / restart on the host.
7. **Report findings ranked blocker / high / medium / low**, one line each with `file:line` and the observed error or doc-based mechanism. Apply fixes only after being asked; leave the work uncommitted unless the user asks to commit.

## Pitfalls

**`env_file` is relative to the compose file, not the repo root or your shell cwd.** A compose at `/root/docker-compose.yml` with `env_file: app.env` will not find `/root/app/app.env`; write `env_file: app/app.env`. `docker compose config -q` surfaces it as `env file ... not found` — run it from the directory holding the compose file.

**A modified file in `git status` is not a modified file in `git diff`.** ` M` with no hunks means only stat/mtime changed (checkout, touch, line-ending churn). Compare `git hash-object <path>` with `git rev-parse HEAD:<path>`; equal hashes mean there is nothing to review, so say so rather than describing phantom changes.

**Compose renders a port mapping that does not match the app's idea of its public URL.** `ports: "8443:443"` with the app's public port variable set to `443` makes the app emit links and redirects on a port nothing listens on; set the public-port variable to the host port visitors actually use (e.g. `8443`) and prefer `Host $http_host` over `$host` in nginx so the port survives.

**Review the proxy in proxy mode, not default mode.** Apps behind a reverse proxy often run in a different listen mode than standalone (plain HTTP on a dedicated port instead of TLS on 80/443). Reading only the compose file and gating concurrency on `nginx -t` won't catch a `502` waiting to happen — check the app's docs for the proxy-mode port and point `proxy_pass` at the service's compose-network name and that port.

**Init-time env vars only apply to a fresh data dir.** `POSTGRES_*`, `RI_ACCEPT_TERMS_AND_CONDITIONS`, Kafka's `CLUSTER_ID` — once the named volume holds an initialized store, changing them does nothing and the container looks like it ignored your edit. To test a change, `docker compose down -v` first (or remove just that service's volume).

**`postgres:latest` migrates its data dir under you.** Postgres 18+ keeps `PGDATA=/var/lib/postgresql/<major>/docker` and declares `/var/lib/postgresql` as the volume, so mounting the pre-18 `/var/lib/postgresql/data` leaves the named volume unused and the data ephemeral. Mount the parent (`postgres_data:/var/lib/postgresql`) — correct for 17 and 18+ alike.

**Kafka needs two advertised listeners, and single-broker replication factors.** One listener cannot feed both `localhost:29092` (host tools) and `kafka:9092` (other containers); advertising the wrong one makes clients connect and then hang. `apache/kafka` is KRaft-only — no ZooKeeper service, `CLUSTER_ID` plus `KAFKA_CONTROLLER_QUORUM_VOTERS` replace it — and on a single broker the offsets/transaction/`KAFKA_DEFAULT_REPLICATION_FACTOR` must be 1 or `__consumer_offsets` never reaches ISR and consumer groups fail. Details: `references/service-recipes.md`.

**Use `kafbat/kafka-ui`, not `provectuslabs/kafka-ui`.** The latter is archived; the kafbat fork keeps the same `KAFKA_CLUSTERS_0_*` env names, so it is a drop-in.

**Healthchecks must probe `127.0.0.1`, never `localhost`.** Busybox `wget` inside slim images prefers `::1`, while most apps bind IPv4-only → `Connection refused` and a container stuck at `(health: starting)` while the UI answers perfectly from the host. Point the probe at a real dependency endpoint too (`/actuator/health`, `/api/health`), and do not start a downstream service on `service_started` when `service_healthy` is available.

**RedisInsight silently skips `RI_REDIS_*` pre-setup unless the EULA is accepted.** Discovery returns early when `agreements.eula` is unset and logs nothing — you get an empty database list and conclude the env vars are unsupported. Set `RI_ACCEPT_TERMS_AND_CONDITIONS=true`. Confirm at the source of truth: `curl localhost:5540/api/databases`, or `docker cp` `/data/redisinsight.db` and read the `database_instance` table.

**Distinguish a port collision from a Windows excluded range.** `Bind for 0.0.0.0:5432 failed: port is already allocated` means something owns it → override the var for that run, keep the conventional default in the file, and tell the user the command. `An attempt was made to access a socket in a way forbidden by its access permissions` means the port sits in a WinNAT/Hyper-V reserved range (555xx is a classic) and no amount of Docker debugging helps → choose another port (15xxx is usually safe).

**Named volumes hide your mistakes across runs.** A stack that "worked yesterday" can be serving the previous container's data, and a schema init never re-runs on a non-empty dir. When behavior contradicts the file, suspect the volume before the YAML.

**A UI's login page tells you which credentials it wants.** CH-UI signs in with the ClickHouse credentials themselves (`POST /api/auth/login`), so adding a password to ClickHouse is not an obstacle to the UI — it *is* the login. Verify a UI's backend path with its API (login probe, `/api/health`, `/api/clusters`) instead of concluding it is broken because a page renders a form.

## Support files

- `templates/compose-stack.yml` — verified Postgres + Kafka (KRaft) + Redis + kafka-ui + RedisInsight, credentials overridable, header documents both address forms.
- `references/service-recipes.md` — per-service env vars that matter, smoke-test commands, and how to inspect each service's state (includes a verified ClickHouse + CH-UI block).
- `references/nginx-reverse-proxy.md` — checklist for auditing a compose + nginx reverse-proxy diff, the known-good nginx upstream block (WebSocket map, timeouts, 512m uploads, buffering off), and Fluxer's proxy-mode settings in full.
- `scripts/verify-stack.sh` — end-to-end smoke test of a running stack, including the auth-enforcement checks.

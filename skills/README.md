# Project skills (Hermes Agent)

Skill files for this repository's stack: C# (.NET 10) and Go microservices on Postgres, Kafka and
ClickHouse, plus CI/CD, git practice, cross-platform dev and high-load patterns.

```
skills/
  microservices/
    dotnet-microservices/   C# services: Npgsql, Confluent.Kafka, outbox, health checks, OTel
    go-microservices/       Go services: pgx, franz-go, errgroup, shutdown, runtime tuning
    postgres-highload/      indexing, partitioning, SKIP LOCKED, pooling, monitoring
    kafka-messaging/        topic/key design, producer durability, consumer groups, CLI recipes
    clickhouse-analytics/   MergeTree, AggregatingMergeTree + MVs, ingestion, query rules
    ci-cd-pipelines/        GitHub Actions for .NET + Go, integration services, image builds
    git-workflow/           trunk-based flow, rebase, recovery, gh PR loop
    cross-platform-dev/     bash vs PowerShell, paths, CRLF, signals, Docker Desktop/WSL2
    highload-patterns/      deadlines, retries, idempotency, outbox/saga, capacity, load tests
  software-development/
    local-docker-stacks/    this repo's docker-compose stack (Postgres, Kafka, Redis, ClickHouse + UIs)
```

Each skill is a `SKILL.md` with YAML frontmatter (see `microservices/` for the format). Every code
block, SQL statement and CLI recipe in them was executed against the compose stack in this repo
(.NET 10.0, Go 1.27, Postgres 19.0, Kafka 4.3, ClickHouse 26.11).

This set replaces the earlier `initialSkills/` and `newSkills/` folders; they are still in git
history (`git show b2642c3:skills/initialSkills`) if you want something back.

## Loading them

These are written in the format Hermes Agent loads from `~/.hermes/skills/<category>/<name>/SKILL.md`.
To make Hermes pick this repo's copy up automatically in a project session, copy or symlink the
folders into the repo-local skills dir and trust the project once:

```bash
mkdir -p .hermes/skills && cp -r skills/microservices skills/software-development .hermes/skills/
hermes skills trust          # repo-local skills: ./.hermes/skills, ./.agents/skills
```

Or copy them into your personal library: `cp -r skills/* ~/.hermes/skills/`.

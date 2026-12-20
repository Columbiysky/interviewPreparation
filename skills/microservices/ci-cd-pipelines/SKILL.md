---
name: ci-cd-pipelines
description: "Use when writing or fixing CI/CD for .NET and Go services."
version: 1.0.0
author: Hermes Agent
license: MIT
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [ci-cd, github-actions, pipelines, docker, dotnet, go, deployment, dora]
    related_skills: [local-docker-stacks, dotnet-microservices, go-microservices, git-workflow]
---

# CI/CD pipelines for polyglot microservices

GitHub Actions-first (the patterns port to GitLab CI/Azure DevOps), covering a repo holding .NET and Go
services with Postgres/Kafka/ClickHouse dependencies. YAML below is syntactically valid Actions; verify
actions versions against the marketplace once a year — they move (`checkout` v4/v5, `setup-dotnet` v4/v5).

## When to Use

- Creating or fixing a pipeline for building, testing, containerising and deploying services
- Adding integration tests with real Postgres/Kafka, image tagging, approvals, or rollback
- Pipeline is slow, flaky, leaking secrets, or deploying on red
- Don't use for: local compose stacks (`local-docker-stacks`), branching strategy (`git-workflow`)

## Pipeline shape (fast feedback first)

| Stage | Budget | Fails the build? |
|---|---|---|
| format / lint (`dotnet format --verify-no-changes`, `gofmt -l`, `go vet`) | < 1 min | yes |
| build + unit tests | 2–5 min | yes |
| integration tests (real Postgres/Kafka via service containers or Testcontainers) | 3–8 min | yes |
| container build + push (main/tags only) | 3–6 min | yes |
| deploy staging → smoke → deploy prod | per env | manual gate on prod |

Parallel jobs for independent languages; `needs:` for the image build to wait for tests. Cache everything
downloadable, cache nothing that changes per commit.

## Reference workflow

```yaml
name: ci
on:
  push:
    branches: [main]
    tags: ['v*']
  pull_request:
    branches: [main]

permissions:
  contents: read
  packages: write
  id-token: write            # OIDC to cloud, no long-lived keys

concurrency:
  group: ci-${{ github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}

env:
  DOTNET_NOLOGO: 'true'
  DOTNET_CLI_TELEMETRY_OPTOUT: '1'
  REGISTRY: ghcr.io

jobs:
  dotnet:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4   # pin to a commit SHA in regulated repos
      - uses: actions/setup-dotnet@v4
        with:
          dotnet-version: '10.0.x'
          cache: true            # needs packages.lock.json committed
      - run: dotnet restore InterviewPrep.slnx --locked-mode
      - run: dotnet build InterviewPrep.slnx -c Release --no-restore
      - run: dotnet test InterviewPrep.slnx -c Release --no-build --logger trx --results-directory TestResults
      - uses: actions/upload-artifact@v4
        if: always()
        with:
          name: dotnet-test-results
          path: TestResults/*.trx

  go:
    runs-on: ubuntu-latest
    defaults:
      run: { working-directory: src/go-service }
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-go@v5
        with:
          go-version-file: src/go-service/go.mod
          cache-dependency-path: src/go-service/go.sum
      - run: test -z "$(gofmt -l .)"
      - run: go vet ./...
      - run: go test ./... -race -count=1 -coverprofile=cover.out
      - uses: actions/upload-artifact@v4
        with: { name: go-coverage, path: src/go-service/cover.out }

  integration:
    runs-on: ubuntu-latest
    services:
      postgres:
        image: postgres:latest
        env:
          POSTGRES_USER: postgres
          POSTGRES_PASSWORD: postgres
          POSTGRES_DB: interview
        ports: ['5432:5432']
        options: >-
          --health-cmd "pg_isready -U postgres"
          --health-interval 5s --health-timeout 5s --health-retries 10
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-dotnet@v4
        with: { dotnet-version: '10.0.x' }
      - run: dotnet test tests/dotnet-api.Tests -c Release
        env:
          ConnectionStrings__Postgres: Host=localhost;Port=5432;Database=interview;Username=postgres;Password=postgres

  image:
    needs: [dotnet, go]
    if: github.event_name != 'pull_request'
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: docker/setup-buildx-action@v3
      - uses: docker/login-action@v3
        with:
          registry: ${{ env.REGISTRY }}
          username: ${{ github.actor }}
          password: ${{ secrets.GITHUB_TOKEN }}
      - id: meta
        uses: docker/metadata-action@v5
        with:
          images: ${{ env.REGISTRY }}/${{ github.repository }}/dotnet-api
          tags: |
            type=sha,format=long
            type=semver,pattern={{version}}
      - uses: docker/build-push-action@v6
        with:
          context: .
          file: src/dotnet-api/Dockerfile
          push: true
          tags: ${{ steps.meta.outputs.tags }}
          labels: ${{ steps.meta.outputs.labels }}
          cache-from: type=gha
          cache-to: type=gha,mode=max
          provenance: true
          sbom: true
```

## Caching and speed

- `setup-dotnet` with `cache: true` keys on `packages.lock.json` — enable lock files in the repo (`RestorePackagesWithLockFile=true` in `Directory.Build.props`) and use `--locked-mode` restore so a floating version cannot change between CI runs.
- `setup-go` caches modules by `go.sum`; `cache-dependency-path` is required when `go.sum` is not at the repo root.
- Docker layer cache via `type=gha,mode=max`; order Dockerfile layers: restore deps (`COPY *.csproj` → `dotnet restore`) before copying source.
- `concurrency` with `cancel-in-progress` on PRs kills superseded runs; don't cancel runs on `main`.
- Upload test results/coverage always (`if: always()`), not only on failure.

## Integration tests in CI

- GitHub service containers expose ports on `localhost` of the runner; health `options` are required or the job starts before the DB.
- Kafka as a service container needs KRaft env vars (see `local-docker-stacks` template) or use Testcontainers in the test project (works on `ubuntu-latest` because Docker is available).
- Keep integration tests hermetic: unique database/schema per run, drop after, never share a DB between parallel jobs.
- Windows runners (`windows-latest`) for Windows-only code paths; default shell there is PowerShell — use `shell: bash` for POSIX scripts. They cost ~2× and lack Docker on some plans.

## Migrations and deploys

- Migrations are a **separate job** before deploy, run once (not by every replica at startup).
- Expand → migrate → contract: add nullable column / new table in release N, backfill in N+1, drop old in N+2. Never ship a destructive migration in the same release as code that still reads the old shape.
- Deploy immutable artifacts: promote the same image digest (`@sha256:…`) through staging → prod; never rebuild per environment.
- Prod deploys behind an `environment:` with required reviewers; secrets come from environment secrets or OIDC federation, never from committed files.
- Rollback = redeploy the previous digest (kubectl rollout undo / compose pull of previous tag). A rollback must not require running a `down` migration — expand/contract makes that true.
- Smoke test after staging deploy (hit `/health/ready` and one real read path) before promoting.

## Pipeline hygiene

- `permissions:` minimal; `pull_request_target` only with no checkout of PR code (it has secrets write access).
- Pin third-party actions to a full commit SHA; Dependabot/Renovate keeps them fresh.
- Never echo secrets; mask derived values with `::add-mask::`.
- Fail on warnings in C# (`<TreatWarningsAsErrors>` or `-warnaserror` per job) and on unformatted Go; warnings accumulate silently otherwise.
- Track DORA-ish signals: pipeline duration, change failure rate, time to restore (rollback time), deployment frequency.

## Pitfalls

- `actions/setup-dotnet` without a version or `global.json` takes the newest SDK on the runner — pin `global.json` or `dotnet-version` to the major used locally.
- CI is Linux but dev is Windows: CRLF scripts break in the Dockerfile (`entrypoint.sh: /bin/bash^M`) — `.gitattributes` with `eol=lf` (see `cross-platform-dev`).
- `dotnet test` returns 0 when zero tests were found in some filter combinations; assert a test count or ensure discovery works (`--logger trx` + parse).
- `go test -race` requires cgo/gcc; on `windows-latest` it needs a C toolchain (present on `ubuntu-latest` by default).
- Cache keys that omit the lockfile (or include `github.sha`) either never hit or poison the cache with stale deps.
- Service containers on `localhost` are IPv4; a `localhost`-preferring-`::1` client (busybox wget, some JDBC/librdkafka configs) fails — use `127.0.0.1`.
- A job matrix over 4 languages × 3 OS × 2 versions is 24 runners — trim to what actually catches bugs.

## Verification

- The workflow YAML parses (`python -c "import yaml,sys; yaml.safe_load(open(sys.argv[1]))" .github/workflows/ci.yml`).
- A failing test, gofmt violation or vet error turns the pipeline red locally reproducible (`act` or plain commands).
- On `main`: image tagged with `sha-<40>` is pushed, deployable digest recorded, staging smoke green.
- A deliberate revert commit deploys cleanly without a DB rollback.

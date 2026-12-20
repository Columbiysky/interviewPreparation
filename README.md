# interview-prep

Local dev sandbox: a Docker Compose stack with the usual suspects plus two runnable starters
(C# minimal API, Go HTTP service) and a VS Code workspace wired to build, test, run and debug both.

## Prereqs

| Tool | Version verified here |
|---|---|
| Docker + Compose | Docker 29.10, Compose v5.8 |
| .NET SDK | 10.0.405 |
| Go | 1.27.4 |
| VS Code | 1.150 |

## Layout

```
docker-compose.yml        # postgres, kafka, redis, clickhouse + 3 web UIs
InterviewPrep.slnx        # .NET solution (slnx = the XML solution format, .NET 9+)
go.work                   # ties src/go-service into the workspace root so gopls resolves it
src/dotnet-api/           # C# minimal API  (/health, /api/greet/{name})
src/go-service/           # Go net/http service (/health, /api/greet/{name})
tests/dotnet-api.Tests/   # xunit tests for the C# API
.vscode/                  # tasks, launch, settings, recommended extensions
```

## The stack

`docker compose up -d` (see the note on port 5432 below), `docker compose down -v` to wipe volumes.

| Service | From your machine | From another container | Credentials |
|---|---|---|---|
| Postgres | `localhost:5432` | `postgres:5432` | `postgres` / `postgres`, db `interview` |
| Kafka (KRaft) | `localhost:29092` | `kafka:9092` | none (PLAINTEXT) |
| Redis | `localhost:6379` | `redis:6379` | password `redis` |
| ClickHouse | `localhost:8123` (HTTP), `localhost:9000` (native) | `clickhouse:8123` | `default` / `clickhouse`, db `demo` |
| Kafka UI | http://localhost:8080 | — | — |
| RedisInsight | http://localhost:5540 | — | Redis password is pre-loaded |
| CH-UI (ClickHouse) | http://localhost:3488 | — | sign in with `default` / `clickhouse` |
| ClickHouse Play UI | http://localhost:8123/play | — | same ClickHouse credentials |

Everything is overridable: `POSTGRES_PASSWORD=... CLICKHOUSE_PASSWORD=... docker compose up -d`.

Quick ClickHouse check without a UI:

```bash
curl -s 'http://localhost:8123/?user=default&password=clickhouse' --data-binary 'SELECT version()'
```

> Port 5432 is often already taken by another local Postgres. If `up` fails with
> `port is already allocated`, run `POSTGRES_PORT=15432 docker compose up -d`.

## C#

All commands run from the repo root.

```bash
dotnet restore InterviewPrep.slnx          # restore NuGet packages
dotnet build  InterviewPrep.slnx -c Debug  # build everything in the solution
dotnet test   InterviewPrep.slnx           # run xunit tests
dotnet run --project src/dotnet-api --launch-profile http   # http://localhost:5080
dotnet watch --project src/dotnet-api run --launch-profile http   # hot reload
```

Adding things:

```bash
# new project (webapi | web | console | classlib | worker | grpc | xunit | nunit | mstest)
dotnet new webapi -n Billing -o src/billing
dotnet sln InterviewPrep.slnx add src/billing/Billing.csproj

# new test project wired to an existing project
dotnet new xunit -n Billing.Tests -o tests/billing.Tests
dotnet sln InterviewPrep.slnx add tests/billing.Tests/Billing.Tests.csproj
dotnet add tests/billing.Tests/Billing.Tests.csproj reference src/billing/Billing.csproj

# new solution, if you ever want a second one
dotnet new sln -n Playground

# dependencies
dotnet add src/billing/Billing.csproj package Microsoft.EntityFrameworkCore.Sqlite
dotnet add src/billing/Billing.csproj package Microsoft.Extensions.Http --version 10.0.0
```

Verify a specific test or filter by name:

```bash
dotnet test tests/dotnet-api.Tests --filter "FullyQualifiedName~GreeterTests"
```

## Go

The module lives in `src/go-service`, so run Go commands from that directory (or rely on `go.work`
from the root for language-server support — `go build ./...` from the root does not work).

```bash
cd src/go-service
go vet ./...        # static checks
go build ./...      # compile
go test ./... -count=1 -v   # tests
go run .            # http://localhost:8082 (PORT env var to change)
go build -o bin/go-service .
```

Adding modules and dependencies:

```bash
# new module
mkdir -p src/new-service && cd src/new-service
go mod init example.com/interview/new-service
# then add it to the workspace file at the repo root:
#   go work use ./src/new-service

# add a dependency (writes go.mod + go.sum)
go get github.com/google/uuid@latest
go mod tidy          # drop unused, add missing

# pin / upgrade / remove
go get github.com/google/uuid@v1.6.0
go get github.com/google/uuid@none        # remove the requirement
go list -m all                            # what is actually in the build
```

## VS Code

Open the repo folder — the recommended extensions (C# Dev Kit, Go, Docker, REST Client) are
offered automatically. Then:

- **F5** → pick `C#: DotnetApi`, `Go: go-service`, or the `Both services` compound.
  Breakpoints work in both; the Go config uses `dlv` (the Go extension offers to install it).
- **Ctrl+Shift+B** → `dotnet: build` (the default build task).
- **Ctrl+Shift+P → Run Task** → everything in `.vscode/tasks.json`:

| Task | What it does |
|---|---|
| `dotnet: restore` / `build` / `test` | solution-wide restore, build, xunit |
| `dotnet: run api` / `watch api` | run or hot-reload `src/dotnet-api` on :5080 |
| `dotnet: new project` | `dotnet new` with a template picker + name/path prompts |
| `dotnet: add project to solution` | `dotnet sln add <prompted csproj>` |
| `dotnet: add package` | `dotnet add <prompted csproj> package <prompted id>` |
| `go: tidy` / `build` / `vet` / `test` / `run service` | the Go module equivalents |
| `go: new module` | `go mod init` in a prompted directory |
| `go: add dependency` | `go get <module>@<version>` |
| `verify: everything` | `dotnet: test` then `go: test` |
| `stack: up` / `stack: down` | `docker compose up -d` / `down -v` |

The prompt-driven tasks keep their defaults in the `inputs` block of `.vscode/tasks.json`; edit
there if you dislike the defaults (port, paths, package names).

## Endpoints

```bash
curl -s localhost:5080/health          # {"status":"ok","service":"dotnet-api",...}
curl -s localhost:5080/api/greet/Ada   # {"message":"Hello, Ada!"}
curl -s localhost:8082/health          # {"service":"go-service","status":"ok"}
curl -s localhost:8082/api/greet/Ada   # {"message":"Hello, Ada!"}
```

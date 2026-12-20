---
name: cicd-pipelines
description: Build CI/CD for .NET and Go services.
version: 1.0.0
license: MIT
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [cicd, github-actions, docker, linux, windows]
    related_skills: [dotnet-microservices, go-microservices]
---
# CI/CD

## Procedure
1. Pipeline stages: restore/build -> lint -> unit tests -> integration tests (Testcontainers) -> image build -> scan -> push -> deploy.
2. .NET: `dotnet restore --locked-mode`, `dotnet test --collect:"XPlat Code Coverage"`. Go: `go vet`, `golangci-lint`, `go test -race`.
3. Cache NuGet / Go modules. Pin action versions and base images by digest.
4. Docker: multi-stage, minimal runtime image, non-root, `HEALTHCHECK`. Lint with `hadolint`.
5. Secrets via CI secret store or OIDC federation, never in logs or images.
6. Deploy: immutable image tags (git SHA), rolling or canary, automatic rollback on failed readiness.
7. DB migrations run as a separate step before app rollout.
8. Linux runners: bash with `set -euo pipefail`. Windows runners: PowerShell with `$ErrorActionPreference='Stop'`; mind path separators and line endings.

## Verification
- A PR build is green from a clean cache; the image runs with `docker run` and passes the readiness probe.
---
name: cicd-pipelines
description: CI/CD pipelines: GitHub Actions, GitLab CI, Docker builds, caching, releases. Use when creating or debugging workflows and deployments.
---

# CI/CD

## Principles
- Pipeline stages: lint -> build -> test -> package -> scan -> deploy. Fail fast.
- Pin action/image versions (tag or SHA). Least-privilege `permissions:`.
- Secrets only via the CI secret store; never echo them. Prefer OIDC over long-lived keys.
- Cache dependencies (NuGet `~/.nuget/packages`, Go `~/go/pkg/mod`, npm); key on lockfile hash.
- Deploys must be idempotent and have a rollback step.

## GitHub Actions template (.NET + Go matrix)
```yaml
name: ci
on: [push, pull_request]
permissions: { contents: read }
jobs:
  dotnet:
    runs-on: ${{ matrix.os }}
    strategy: { matrix: { os: [ubuntu-latest, windows-latest] } }
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-dotnet@v4
        with: { dotnet-version: '8.0.x' }
      - run: dotnet test -c Release
  go:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-go@v5
        with: { go-version-file: go.mod }
      - run: go vet ./... && go test ./... -race
```

## Debugging a failed run
1. Read the first failing step log. 2. Reproduce locally (`act`, or same container image). 3. Check cache, env, OS path/line-ending differences. 4. Re-run with debug logging.

## Docker
Multi-stage builds, non-root user, `.dockerignore`, scan with `trivy image`.

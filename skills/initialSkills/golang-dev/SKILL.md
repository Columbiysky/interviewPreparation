---
name: golang-dev
description: Go development: modules, build, test, lint, race detection, profiling. Use for .go files, go.mod, or Go services/CLIs.
---

# Go

## Workflow
1. `go version`, `go env GOOS GOARCH`, check `go.mod`.
2. `go build ./...` then `go vet ./...`.
3. `go test ./... -race -count=1`; coverage: `-coverprofile=c.out && go tool cover -func=c.out`.
4. Lint: `golangci-lint run` if present. Format: `gofmt -s -w .`.

## Rules
- Handle every error; wrap with `fmt.Errorf("ctx: %w", err)`; check with `errors.Is/As`.
- Pass `context.Context` as first argument; honor cancellation.
- Table-driven tests with `t.Run`; use `t.Parallel()` where safe.
- No goroutine without a clear stop condition; use `errgroup`.
- Keep interfaces small and defined at the consumer.

## Cross-compile
`GOOS=windows GOARCH=amd64 go build -o app.exe ./cmd/app`
`GOOS=linux GOARCH=arm64 CGO_ENABLED=0 go build -ldflags="-s -w" ./cmd/app`

## Diagnostics
- `go tool pprof`, `go test -bench . -benchmem`, `GODEBUG=gctrace=1`.
- `go mod tidy`, `go mod why <pkg>`, `govulncheck ./...`.

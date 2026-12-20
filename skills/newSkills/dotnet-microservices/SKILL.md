---
name: dotnet-microservices
description: Design and build C# microservices on .NET.
version: 1.0.0
license: MIT
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [csharp, dotnet, microservices]
    related_skills: [grpc-services, web-api-http, kafka-messaging, postgres-db, cicd-pipelines]
---
# .NET Microservices

## When to Use
- Creating or refactoring a service in C#/.NET.
- Defining service boundaries, sync vs async communication, resilience.
Don't use for: single-process monoliths without service boundaries.

## Procedure
1. Define the boundary: one service owns its data and its schema. No shared DB between services.
2. Pick communication: gRPC for internal sync calls, REST for external clients, Kafka for events.
3. Layout: `Api` / `Application` / `Domain` / `Infrastructure`. Use Generic Host, DI, `IOptions<T>`.
4. Add health checks (`/health/live`, `/health/ready`), structured logging (Serilog), OpenTelemetry (traces + metrics).
5. Resilience via `Microsoft.Extensions.Http.Resilience` / Polly: timeout, retry with jitter, circuit breaker. Retry only idempotent calls.
6. Propagate `CancellationToken` through every async call.
7. Config from env vars, secrets never in the repo. Graceful shutdown on SIGTERM.
8. Dockerfile multi-stage, non-root user, `dotnet publish -c Release`.

## Pitfalls
- Distributed monolith: services that must deploy together.
- Sync call chains > 2 hops; replace with events.
- `HttpClient` created per request (use `IHttpClientFactory`).
- Dual write DB + Kafka without outbox.

## Verification
- `dotnet build -warnaserror && dotnet test`
- `docker build .` succeeds; `/health/ready` returns 200 locally.
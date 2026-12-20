---
name: grpc-services
description: Build gRPC services and clients in C# and Go.
version: 1.0.0
license: MIT
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [grpc, protobuf, csharp, golang]
    related_skills: [dotnet-microservices, go-microservices]
---
# gRPC Services

## When to Use
- Defining .proto contracts, implementing servers/clients, streaming, deadlines.

## Procedure
1. Contracts live in a shared `protos/` repo or folder. Version via package (`orders.v1`). Never reuse or renumber field tags; use `reserved` for removed ones.
2. C#: `Grpc.AspNetCore` (server), `Grpc.Net.ClientFactory` (client), `Grpc.Tools` for codegen. Register clients with `AddGrpcClient<T>()`.
3. Go: `protoc-gen-go` + `protoc-gen-go-grpc` (or `buf generate`). Lint and breaking-change check: `buf lint`, `buf breaking`.
4. Always set a deadline on the client; honor `context`/`CancellationToken` on the server.
5. Errors: return proper status codes (`InvalidArgument`, `NotFound`, `DeadlineExceeded`, `Unavailable`), not generic `Internal`.
6. Add interceptors for logging, auth (JWT metadata), tracing, metrics.
7. Enable `grpc.health.v1` and reflection in non-prod. Test with `grpcurl`.
8. Retries: configure via service config, only for idempotent methods.

## Pitfalls
- HTTP/2 required; fix load balancers/proxies that downgrade to HTTP/1.1.
- Long-lived channels pin to one pod behind L4 LB; use client-side LB or L7 proxy.
- Large messages: default 4 MB limit; prefer streaming.

## Verification
- `grpcurl -plaintext localhost:5000 list`
- `buf breaking --against '.git#branch=main'` is clean.
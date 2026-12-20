---
name: web-api-http
description: Design REST Web APIs and HTTP client calls.
version: 1.0.0
license: MIT
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [rest, http, aspnetcore, openapi]
    related_skills: [dotnet-microservices, go-microservices]
---
# Web API and HTTP Communication

## Procedure
1. Resources are nouns, plural: `/orders/{id}`. Correct verbs and codes: 201 + `Location`, 204, 400/422, 404, 409, 429.
2. Errors in RFC 9457 Problem Details (`AddProblemDetails()` in ASP.NET Core).
3. Validate input at the edge (FluentValidation / DataAnnotations). Never trust client IDs for authorization.
4. Pagination (cursor preferred), filtering, `ETag`/`If-Match` for concurrency.
5. Idempotency: `Idempotency-Key` header for POST that create resources.
6. Versioning in URL or header; document with OpenAPI (Swashbuckle / `Microsoft.AspNetCore.OpenApi`).
7. Auth: JWT bearer / OAuth2; CORS allow-list; rate limiting (`AddRateLimiter`).
8. Client side: `IHttpClientFactory` (typed clients), timeouts, resilience handler, correlation ID header, `HttpCompletionOption.ResponseHeadersRead` for large bodies.
9. Go: `net/http` with `ServeMux` patterns, middleware chain, `http.Client{Timeout: ...}`.

## Pitfalls
- `new HttpClient()` per call causes socket exhaustion.
- Retrying non-idempotent POST without a key.
- Leaking stack traces in responses.

## Verification
- `curl -i` the happy path and each error path; OpenAPI spec diff is reviewed.
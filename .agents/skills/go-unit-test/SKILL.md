---
name: go-unit-test
description: >-
  Use this skill when writing, refactoring, or reviewing unit tests in this
  custom go-zero API service (handler -> logic -> service -> repo -> dao with
  pure domain core and GORM). Defines layer-by-layer testing strategy,
  interface-based stubbing/mocking, table-driven vs scenario-style conventions,
  concurrent fixture hygiene, integration test isolation, and race verification.
---

# Go Unit Testing Specification (5-Layer Go-Zero + Domain + GORM)

> **Authority**: Aligns with Principle VI of [.specify/memory/constitution.md](../../../.specify/memory/constitution.md).

## 1. Layer-by-Layer Testing Strategy

Focus unit testing effort where business risk is highest, and isolate DB-dependent tests cleanly:

| Layer | Priority | Default `go test`? | What & How to Test |
| :--- | :--- | :--- | :--- |
| **`internal/domain/`** | **Required** | Yes (zero I/O) | Test all pure entity/VO methods, state transitions, and invariants directly. |
| **`internal/service/`** | **Required** | Yes (zero I/O) | Use `domain.*Repo` and `domain.UnitOfWork` stubs for business rules, auth/tenant isolation, idempotency and error mapping. Check that validation failures bypass the UoW, repository errors leave the callback and commit failures suppress success results. Verify actual commit and rollback in integration tests. |
| **`internal/repo/`** | **When stateful** | Yes (zero I/O) | Required whenever the repo orchestrates Redis cache or multi-table assembly: inject stub `dao.*DAO` interfaces (and fake/in-memory cache) to test `model <-> domain` mapping, cache hit/miss backfill, and cache-delete failure degradation. |
| **`internal/logic/`** | **When non-trivial** | Yes (zero I/O) | Inject stub `service.*Service` interfaces into `svc.ServiceContext` to verify `types <-> domain` conversion and error propagation. |
| **`internal/handler/`** | **Protocol checks** | Yes (zero I/O) | Use `net/http/httptest` (`NewRequest` + `NewRecorder`) with mocked `ServiceContext` to test `httpx.Parse`, auth context extraction, HTTP status codes, and JSON payloads. |
| **`internal/dao/`** | **Integration** | **No** (`//go:build integration`) | **Do NOT use `go-sqlmock`** to match brittle GORM-generated SQL strings. Test real SQL queries, unique constraints, and optimistic locks under `//go:build integration` against a real test DB / container. |

> **Zero I/O Clarification**: "Zero I/O" means no external process or service; in-process loopback listeners (e.g., `httptest`, fake in-process SMTP servers for testing `net/smtp`) are allowed.

---

## 2. Coding Standards for Unit Tests

1. **Black-Box Package Preference (and Valid Same-Package Cases)**:
   - Prefer `package <pkg>_test` so tests exercise exported interfaces and behavior rather than private internals.
   - Same-package tests (`package <pkg>`) are allowed only for three reasons, and **MUST document the reason in a comment**:
     1. Testing unexported pure helper functions;
     2. Injecting unexported test options/sinks (e.g., log sink, custom random source);
     3. Accessing unexported `context` keys.
2. **Table-Driven vs Scenario-Style `t.Run`**:
   - Use **table-driven tests** (`tests := []struct{ ... }{ ... }` + `t.Run`) whenever cases share a uniform input/expected shape.
   - When test cases require distinct setup steps or distinct assertion flows, **scenario-style `t.Run`** is permitted so tests stay readable — each scenario MUST still assert all relevant outputs and critical side effects.
   - Name subtests descriptively by behavior (e.g., `success_cancel_pending`, `idempotent_already_canceled`, `reject_cross_tenant`).
3. **Parallelism, Global State & Concurrent Fixture Hygiene**:
   - Mark pure in-memory unit tests, subtests, AND parallel-safe integration tests with `t.Parallel()` (enforced by `paralleltest`).
   - Test helpers MUST call `t.Helper()` (enforced by `thelper`).
   - Never mutate global `logx` writers in tests; production code should accept an injected log sink parameter (thin adapter lines wiring global `logx` do not require unit test coverage).
   - Never share mutable package-level state, never depend on execution order, and never use `time.Sleep` to wait on goroutines (inject a clock `func() time.Time` or synchronize via channels/`context`).
   - **Fixture concurrency safety**: Finish configuring test fixtures/fake servers before launching goroutines; guard cross-goroutine state with a mutex or channel. Integration tests MUST generate unique keys/emails (with random suffix, not timestamp alone) so parallel runs and repeated runs never collide.
4. **Stubbing & Mocking Rules**:
   - Prefer lightweight function-field stubs implementing the layer interface (see [add-gozero-api examples](../../add-gozero-api/examples/create-order-flow.md)) or the repository's single standard mock generator (`mockgen` / `mockery`). Never mix multiple mocking libraries in one repo.
   - Always assert **critical side effects**, not just return values (e.g., verify write methods were **not** called on validation error or idempotent hit, and verify exact normalized fields passed to `Repo.Create`).
5. **Error & Value Assertions**:
   - Check business/domain errors with `errors.Is` or `errors.As`.
   - **Two narrow exceptions** where `strings.Contains(err.Error(), ...)` is permitted:
     1. **Security assertions** verifying that secrets/passwords/tokens are *not* echoed in error text;
     2. **Startup/configuration validation errors** intended for human operators that have no typed error.
   - Any new error that callers or tests need to branch on MUST be defined as a sentinel error or typed error.
   - Assert every meaningful output field and error path; avoid asserting only `err == nil`.
6. **Spec / SDD Traceability**:
   - When implementing from an SDD or Spec Kit `spec.md`, every row in the Acceptance Test Cases table MUST have a 1:1 corresponding `t.Run` subtest.
   - Even without a spec table, always cover at minimum: **happy path**, **invalid input**, **not-found / cross-tenant isolation**, **invalid state / conflict**, and **downstream dependency failure**.

---

## 3. Forbidden Anti-Patterns

- **Never** require a live MySQL, Redis, or external network call in default `go test ./internal/...`.
- **Never** use `go-sqlmock` to assert raw GORM SQL regexes.
- **Never** replace global `logx` writers in unit tests.
- **Never** delete tests, add `t.Skip()`, or weaken assertions to make a failing test suite pass.
- **Never** test only the happy path while ignoring error and rollback branches.

---

## 4. Verification Commands

Default unit & static checks (note: `-race` requires a C compiler on the host):

```bash
go test -race -count=1 ./internal/...
golangci-lint run ./...   # covers integration-tagged files when run.build-tags: [integration] is set
```

Optional coverage check on changed `domain`/`service` packages:

```bash
go test -race -count=1 -cover ./internal/domain/... ./internal/service/...
```

Integration tests (start ephemeral test dependencies first via `compose.test.yaml`, export the repo's test DB/Redis env vars, then run):

```bash
docker compose -f compose.test.yaml up -d
go test -tags=integration -race -count=1 ./internal/...
docker compose -f compose.test.yaml down -v
```

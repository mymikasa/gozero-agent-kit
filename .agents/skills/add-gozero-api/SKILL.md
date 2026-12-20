---
name: add-gozero-api
description: >-
  Use this skill when adding or modifying an HTTP API endpoint or business module
  in a customized go-zero API service using GORM, httpx, a pure domain core, and
  the five-layer call chain (handler -> logic -> service -> repo -> dao). Guides
  goctl vs manual scaffolding without overwriting custom code, enforces strict
  layer and model boundaries, and runs verification checks.
---

# Add Go-Zero API Endpoint (Custom 5-Layer + Domain + GORM)

> **Architecture Authority**: Follow [.specify/memory/constitution.md](../../../.specify/memory/constitution.md) as the Single Source of Truth for architecture and engineering red lines.

## Step 0: Resolve Input Spec (Tiered SDD / Spec Kit Intake)

Identify which specification mode drives this task before planning or coding:

- **Mode A — Lightweight Single-Page SDD** (small feature, e.g. `docs/sdd/<feature>.md`):
  - Read the SDD in full. Follow its `Scaffolding Mode`, `Allowed Scope`, `API Contract`, `DB/Tx/Cache` rules, and map every row of its Acceptance Test table directly into `service_test.go`.
- **Mode B — Full Spec Kit** (medium/large feature, e.g. `specs/<feature>/`):
  - Read `.specify/memory/constitution.md`, `spec.md`, `plan.md`, and `tasks.md` (if present).
  - During `/speckit-plan`: structure the technical plan bottom-up (`model -> dao -> domain -> repo -> service -> logic -> handler -> svc`) and pass every Constitution Check.
  - During `/speckit-implement`: execute `tasks.md` in order, checking off completed items as each layer and its tests pass.
- **Mode C — Direct Prompt (No Spec File Yet)**:
  - For trivial edits, confirm any ambiguous rules (idempotency, error status codes, DDL changes) before editing. For multi-table or stateful features, recommend creating a lightweight SDD (`docs/sdd/_template.md`) or running Spec Kit first.

## Pre-Flight: Inspect Target Repository First

Before writing code, inspect the existing repository so generated code matches local conventions:

1. Read `go.mod` to confirm the exact module path and Go version.
2. Locate existing implementations of:
   - Error handling / `httpx.SetErrorHandlerCtx` mapping
   - Unit of Work (UoW) contract, repository implementation and DAO transaction wiring (`internal/domain`, `internal/repo`, `internal/dao`)
   - One existing golden-reference endpoint across `handler`, `logic`, `service`, `repo`, `dao`, `domain`, and `model`
3. Check whether the target module is managed via `api/*.api` + `goctl` or maintained manually (inspect `api/`, `Makefile`, and recent git history of `internal/handler/routes.go`).
4. **Escalation check**: Stop and confirm with the user before proceeding if the task requires:
   - Modifying an existing table schema (DDL) or breaking an existing API response contract
   - Changing global `httpx` error handlers or auth middleware
   - Adding a new third-party dependency to `go.mod`

---

## Step 1: Scaffold the API Entry (Prevent `goctl` Overwrite)

Choose **exactly one** branch based on how the target module is maintained:

### Branch A — `.api`-Managed Module (Use `goctl` Carefully)
1. Update or add the route and DTOs in `api/<module>.api` (imported by `api/app.api`).
2. Run the project's documented generation command (e.g. `make gen-api` or `goctl api go ...`; include `--home ./.goctl` if a custom template directory exists).
3. **Mandatory diff audit**: Immediately inspect `git diff` on:
   - `internal/handler/routes.go`
   - `internal/types/`
   - `internal/svc/servicecontext.go`
   Restore any manually maintained middleware, custom routes, or wiring that `goctl` accidentally reverted.

### Branch B — Manually Maintained Module (Do NOT Run `goctl`)
1. **Never run `goctl`** against manually maintained modules.
2. Manually add:
   - Request/Response DTOs in `internal/types/` (with `json` / `form` / `path` tags)
   - Route registration and middleware binding in `internal/handler/routes.go`
   - Handler file in `internal/handler/<module>/`
   - Logic file in `internal/logic/<module>/`

---

## Step 2: Implement Bottom-Up Across All Layers

Strictly follow the single-direction dependency chain and three-model boundary:

```text
handler -> logic --(types <-> domain)--> service -> repo --(domain <-> model)--> dao
```

Read [examples/create-order-flow.md](./examples/create-order-flow.md) when you need a complete reference implementation of all layers, and read [references/gorm-and-tx.md](./references/gorm-and-tx.md) whenever writing DB queries, updates, or multi-table transactions.

Implement in this order:

1. **`internal/model/` (PO)**
   - Define or update the 1:1 database table struct with `gorm` tags only.
   - Never expose `model` structs directly in HTTP responses or `service` signatures.

2. **`internal/dao/` (Single-Table GORM Access)**
   - One DAO per table; this is the **only** business layer allowed to import `gorm.io/gorm`.
   - Expose a focused interface (e.g. `OrderDAO`) implemented by an unexported/concrete struct with `var _ OrderDAO = (*orderDAO)(nil)`.
   - Use `d.db.WithContext(ctx)` for every single-table operation. The DAO transaction adapter uses GORM `Transaction` to bind all participating DAOs to one `txDB` and exposes only DAO interfaces.
   - Map `gorm.ErrRecordNotFound` to the corresponding `domain` sentinel error (e.g. `domain.ErrOrderNotFound`) via `errors.Is`.
   - Never access Redis, call external APIs, or put business branching in `dao`.

3. **`internal/domain/` (Zero-Dependency Core)**
   - Define entities, value objects, pure methods (e.g. `CanCancel()`), sentinel errors and repository interfaces. Add `UnitOfWork` and focused `TxRepositories` interfaces when needed.
   - **Hard constraint**: `internal/domain` must import only Go stdlib (never `gorm`, `go-zero`, `types`, `model`, or outer `internal/*` packages).

4. **`internal/repo/` (Domain Repository)**
   - Implement `domain.*Repo` (with `var _ domain.OrderRepo = (*orderRepo)(nil)`), injecting DAO dependencies via **interfaces** (never concrete `*dao.Xxx` structs).
   - Own `model <-> domain` conversion, cache orchestration and multi-table assembly. Implement `domain.UnitOfWork` by constructing fresh repositories per callback via the DAO transaction interface.
   - Never import `gorm.io/gorm` or write raw SQL in `repo`.

5. **`internal/service/` (Business Rules & Transaction Boundary)**
   - Expose a focused interface (e.g. `OrderService`) with `var _ OrderService = (*orderService)(nil)`. Inject regular `domain.*Repo` or `domain.UnitOfWork` interfaces as needed.
   - Ordinary reads and independent single writes may use regular repositories. The outermost service calls `uow.Do(ctx, ...)` for multi-table writes and other atomic operations. Use only the supplied repositories, pass the request `ctx` and propagate errors. Never open a nested independent transaction or retain scoped repositories.
   - Never invoke external HTTP/MQ calls inside a DB transaction callback.
   - Never import `internal/types`, `internal/dao`, or `gorm.io/gorm`.

6. **`internal/logic/` (API Use-Case Adapter)**
   - Convert `types.Req` -> `domain` inputs, invoke `l.svcCtx.<XxxService>` (via its interface), and convert `domain` outputs -> `types.Resp`.
   - **Never** instantiate or call another `logic` from inside a `logic`.
   - **Never** call `repo`, `dao`, or `gorm` directly from `logic`.

7. **`internal/handler/` (HTTP Protocol Adapter)**
   - Parse request via `httpx.Parse(r, &req)`, extract auth/tenant metadata from `r.Context()`, call `logic`, and respond exclusively with `httpx.OkJsonCtx` / `httpx.ErrorCtx`.
   - Never bypass `httpx` with raw `w.Write` / `json.Marshal`, and never place business logic in `handler`.

8. **`internal/svc/servicecontext.go` (Dependency Wiring)**
   - Wire new dependencies strictly bottom-up: `DAO -> Repo -> Service`, and store exposed services on `ServiceContext` as **interfaces**.
   - Keep `ServiceContext` free of business logic.

---

## Step 3: Write Unit Tests

Follow the full unit testing standard in [go-unit-test](../go-unit-test/SKILL.md):
1. Add table-driven unit tests (`package <pkg>_test`, `t.Parallel()`) for new `domain` and `service` logic (and `repo` when caching/multi-table assembly is present), mapping every SDD/spec Acceptance Case 1:1 to a `t.Run` subtest.
2. Use repository and `domain.UnitOfWork` stubs to cover success, invalid input, not-found/cross-tenant isolation, conflicts and begin/write/commit failures. Assert callback errors and side effects. Verify actual commit and rollback in integration tests.
3. Never use `go-sqlmock` on `dao`; isolate real DB tests behind `//go:build integration`.

---

## Step 4: Verify & Self-Review

Before reporting completion, verify all items in [references/review-checklist.md](./references/review-checklist.md) and run:

```bash
golangci-lint run ./...
go test -race ./internal/...
```

Rules for verification:
- Fix every linter warning (especially `depguard`, `errorlint`, `errcheck`, `contextcheck`) and test failure.
- Never delete, skip, or weaken assertions in existing tests to make checks pass.
- Do not leave unused `goctl`-generated files or unintended `git diff` changes in `routes.go` / `types.go` / `servicecontext.go`.

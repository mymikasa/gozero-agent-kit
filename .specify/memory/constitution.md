# Project Constitution (Custom Go-Zero API)

> **Single Source of Truth**: This constitution defines the non-negotiable architectural and engineering principles for this repository. All Spec Kit plans (`/speckit-plan` Constitution Check), lightweight SDDs, and agent implementations MUST comply with these rules.

---

## Principle I — Custom Go-Zero Dialect
1. **API-Only**: This service uses `go-zero` HTTP API only (no go-zero RPC / `.proto`).
2. **HTTP Transport (`httpx`)**: All request parsing and responses MUST use `httpx.Parse`, `httpx.OkJsonCtx`, and `httpx.ErrorCtx` (with centralized `httpx.SetErrorHandlerCtx`). Bypassing `httpx` via raw `w.Write` / `json.Marshal` is forbidden.
3. **ORM Override (GORM Only)**: Database access MUST use **GORM**. Introducing `github.com/zeromicro/go-zero/core/stores/sqlx` or `goctl model` is strictly forbidden.
4. **`goctl` Overwrite Guard**: Both `.api` + `goctl` and manual route/handler maintenance coexist.
   - Never run `goctl` against manually maintained modules.
   - Whenever `goctl` is executed, audit `git diff` immediately (or compare against pre-edit backup if not yet a git repository; initializing git is recommended) on `internal/handler/routes.go`, `internal/types/`, and `internal/svc/servicecontext.go` to ensure zero custom code is overwritten.

---

## Principle II — Strict Five-Layer Unidirectional Architecture
All request execution and package dependencies MUST flow strictly top-down:

`handler -> logic -> service -> repo -> dao`

- **`internal/handler/`**: HTTP protocol adapter only (parse, extract auth/tenant from `r.Context()`, call `logic`, `httpx` response). Zero business logic; production code MUST NOT import `internal/domain`.
- **`internal/logic/`**: Single-API use-case adapter (`types <-> domain` conversion + `service` orchestration). **MUST NOT** call another `logic`, `repo`, `dao`, or `gorm`.
- **`internal/service/`**: Core business rules, domain orchestration, and **database transaction boundaries**. **MUST NOT** import `internal/types`, `internal/dao`, or `gorm.io/gorm`.
- **`internal/repo/`**: Domain repository (multi-source orchestration such as Redis cache + MySQL `dao`, multi-table assembly, `domain <-> model` conversion). **MUST NOT** import `gorm.io/gorm` or `internal/types`.
- **`internal/dao/`**: Single-table GORM data access (one DAO per table). The **only** business layer permitted to import `gorm.io/gorm`. **MUST NOT** access Redis, call external APIs, or contain business branching.
- **`internal/pkg/`**: Shared infrastructure adapters (e.g. `db`, `errs`, `hasher`, `jwtx`, `mail`). May import `internal/domain` to implement domain interfaces or map domain errors; **MUST NOT** import `internal/types`, `internal/model`, or any of the five business layers (`handler`/`logic`/`service`/`repo`/`dao`).
- **`internal/svc/`**: Dependency wiring only (strictly bottom-up: `DAO -> Repo -> Service`). Zero business logic.

### Interface-Driven Cross-Layer Interaction
- Layers MUST depend on **interfaces rather than concrete `*struct` implementations** across boundaries (`logic -> service`, `service -> repo`, `repo -> dao`, and `svc.ServiceContext` fields).
- Keep interfaces small and cohesive (avoid god-interfaces). Define domain repository/capability interfaces in `internal/domain/` (or on the consumer side) and expose clean interfaces for `service` and `dao`.
- Every concrete implementation MUST include a compile-time interface assertion: `var _ <Interface> = (*<Impl>)(nil)`.

---

## Principle III — Pure Domain Core & Three-Model Separation
`internal/domain/` is the zero-dependency center shared by `logic`, `service`, and `repo`:
1. **`internal/domain/` MUST import Go standard library only** (never `gorm`, `go-zero`, `types`, `model`, or outer `internal/*` packages).
2. Models are strictly separated into three types with only two conversion boundaries:
   - **`internal/types` (DTO)**: Allowed only in `handler` and `logic`.
   - **`internal/domain` (Entity / VO / Domain Errors / Repo Interfaces)**: Shared across `logic <-> service <-> repo` (and adapters in `internal/pkg/`).
   - **`internal/model` (PO)**: Allowed only in `repo` and `dao`; never returned directly to HTTP callers or `service`.
   - *Test exemption*: Test files (`*_test.go`) are exempt from this restriction where needed (e.g., handler tests wiring a stub `service` into `ServiceContext` speak `domain` types).

---

## Principle IV — Data Integrity, GORM Safety & Transactions
1. **Unit of Work (UoW)**: Define `UnitOfWork.Do(ctx, fn)` and focused `TxRepositories` interfaces in `domain`. `repo` implements the UoW and builds fresh repositories per callback from single-table DAOs bound to the same `txDB` by a DAO transaction interface. Only the DAO layer handles GORM transactions. Every single-table operation MUST use `d.db.WithContext(ctx)`. Never pass transaction handles in `context`.
2. **Transaction boundary**: Ordinary reads and independent single writes may use regular repositories. For multi-table writes and other atomic operations the outermost `service` MUST call `uow.Do(ctx, ...)`. Use only callback-provided repositories, pass the request `ctx` through and return errors. Report success only after `Do` succeeds. Never open a nested independent transaction, reuse transaction-bound repositories or DAOs outside the callback, call external HTTP/RPC services, publish MQ messages or perform heavy CPU work in the transaction.
3. **Zero-Value Update Safety**: Updating struct fields that may hold zero values (`0`, `false`, `""`) MUST use `.Select(...).Updates(...)` or `map[string]any`.
4. **Error Mapping**: `dao` MUST map `gorm.ErrRecordNotFound` (via `errors.Is`) to `domain` sentinel errors. Raw SQL/GORM errors MUST never leak to HTTP clients.
5. **Query & Schema Safety**:
   - All list queries MUST enforce `Offset`/`Limit` with a server-side `pageSize` cap.
   - No N+1 DB queries inside loops; multi-tenant queries MUST filter by `tenant_id`.
   - Never run `AutoMigrate` in production paths; never modify previously merged migration files under `migrations/`.

---

## Principle V — Error Handling, Context, Concurrency & Comments
1. **Handle Once**: An `error` is either wrapped and returned (`fmt.Errorf("...: %w", err)`) OR logged once at the top boundary — never both.
2. **Error Comparison**: Always use `errors.Is` / `errors.As`.
3. **Context Hygiene**: Never create `context.Background()` / `context.TODO()` inside `logic`/`service`/`repo`/`dao`. For async background tasks preserving trace metadata, use `contextx.ValueOnlyFrom(ctx)` with an explicit timeout and `defer cancel()`.
4. **Safe Concurrency**: Bare `go func()` in request paths is forbidden. Use `threading.GoSafeCtx(ctx, ...)` for background tasks and `mr.Finish` or `errgroup.WithContext` + `SetLimit` for bounded fan-out.
5. **Chinese Code Comments**: All new or modified Go code comments (exported types/interfaces/functions and non-obvious business invariants) MUST be written in concise **Chinese** explaining *why* and boundary constraints rather than restating literal code.
   - Applies to `*_test.go` files as well.
   - Keep tool-generated headers (`goctl` headers and `// Code generated ... DO NOT EDIT.`) in original English so linters/tools recognize generated files.
   - Runtime error messages, log text, and test case names are not comments and are not governed by this rule.

---

## Principle VI — Unit Testing & Deterministic Verification Gate
No feature or fix is complete until all testing and deterministic checks pass:
1. **Layer Testing Strategy**:
   - `internal/domain/` and `internal/service/` MUST have zero-I/O unit tests (`package <pkg>_test` preferred, `t.Parallel()`, interface stubs/mocks, asserting both outputs and side effects, checking errors via `errors.Is`/`errors.As`).
   - `internal/repo/` MUST be unit-tested via stubbed `dao` interfaces whenever it handles Redis cache or multi-table assembly; `internal/handler/` uses `net/http/httptest` when testing HTTP protocol behavior.
   - `internal/dao/` MUST NOT use brittle `go-sqlmock` regexes against GORM SQL; real DB query/constraint tests belong under `//go:build integration`.
2. **Zero External Dependencies**: Default `go test -race -count=1 ./internal/...` MUST pass with zero external MySQL/Redis/network dependencies and zero data races. "Zero I/O" means no external process or service; in-process loopback listeners (e.g., `httptest`, fake in-process SMTP servers) are allowed.
3. **Static Gate**: `golangci-lint run ./...` MUST cover `integration`-tagged files (via `run.build-tags: [integration]` in `.golangci.yml` or `--build-tags integration`) and pass with zero errors (enforcing `depguard`, `errorlint`, `errcheck`, `contextcheck`, `bodyclose`, `sqlclosecheck`, `gosec`, `paralleltest`, `nolintlint`, `forbidigo`, `thelper`).
4. **Test Integrity**: Deleting tests, adding `t.Skip()`, or weakening assertions to pass verification is strictly forbidden. Every Acceptance Case in an SDD/spec MUST map 1:1 to a `t.Run` subtest.

---

## Principle VII — Tiered SDD Workflow
Match specification rigor to task complexity:
- **Small features / single endpoints / minor changes**: Use a lightweight single-page SDD (`docs/sdd/<feature>.md` from `docs/sdd/_template.md`) + `add-gozero-api` skill.
- **Medium / large features** (new modules, multi-table transactions, complex state machines, cross-team design review): Use full **Spec Kit** (`specify -> clarify -> plan -> tasks -> implement`) evaluated against this constitution, paired with the `add-gozero-api` skill.

---

## Principle VIII — Containerization & Docker Compose Hygiene
1. **Reproducible Multi-Stage Builds**: `Dockerfile` MUST use multi-stage builds with **full patch-pinned image tags** (never `:latest`), aligned with `go.mod`'s Go version and verified to exist before use; cache `go.mod`/`go.sum` before copying source; build static binaries (`CGO_ENABLED=0 -trimpath -ldflags="-s -w"`).
2. **Secure Minimal Runtime & Timezone Alignment**: Final images MUST install `ca-certificates` and `tzdata`, run as a non-root user, exclude `.git`, `.env*`, and secret-bearing `etc/` via `.dockerignore`, and use exec-form `ENTRYPOINT` for clean `SIGTERM` graceful shutdown. Application container `TZ`, MySQL container `TZ`, and DSN `loc` MUST share the same timezone.
3. **No Baked Secrets & `conf.UseEnv()`**: Production secrets and credentials MUST never be baked into images or hardcoded in Compose files; inject via runtime read-only mounts and environment variables (commit `.env.example`, ignore `.env`). Go-Zero YAML `${VAR}` placeholders require `conf.UseEnv()` in `conf.MustLoad`; secrets containing `$` MUST be injected via environment variables rather than YAML literals.
4. **Compose v2 & Health-Gated Dependencies**: Omit obsolete top-level `version:`; give each Compose file in the same directory a distinct top-level `name:`. Every stateful dependency AND the application service MUST define a `healthcheck` (when no HTTP probe endpoint exists, use Alpine's built-in `nc -z 127.0.0.1 <port>`, never install `curl`). Application services MUST depend on stateful services via `depends_on: condition: service_healthy` with log rotation enabled.

---

## Governance & Escalation
Stop and request explicit human approval before:
- Altering existing DB table schemas (DDL) or breaking public API response fields
- Modifying global auth middleware or global `httpx` error handling
- Adding new third-party dependencies to `go.mod`
- Modifying governance/rule files (`constitution.md`, `AGENTS.md`, `.agents/skills/*`, `.golangci.yml`)
- Modifying `Makefile` verification gate targets (`check`, `lint`, `test`, `vet`)

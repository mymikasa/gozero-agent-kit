# Pre-Completion Review Checklist

Verify every applicable item before marking the task complete:

## Scaffolding & Compatibility
- [ ] If `goctl` was executed, `git diff` was checked on `routes.go`, `types/`, and `servicecontext.go` to confirm zero unintended overwrites.
- [ ] No existing API response field types/meanings were broken.
- [ ] No unapproved dependencies were added to `go.mod`.

## Layer & Model Boundaries
- [ ] `handler` only parses via `httpx.Parse`, extracts auth from `ctx`, calls `logic`, and responds via `httpx.OkJsonCtx` / `httpx.ErrorCtx`.
- [ ] `logic` does NOT call another `logic`, `repo`, `dao`, or `gorm`.
- [ ] `service` does NOT import `internal/types`, `internal/dao`, or `gorm.io/gorm`.
- [ ] `repo` does NOT import `gorm.io/gorm` or `internal/types`.
- [ ] `domain` has zero imports from `gorm`, `go-zero`, `types`, `model`, or outer `internal/*` packages.
- [ ] `model` (PO) structs are never returned directly to HTTP callers.
- [ ] Cross-layer dependencies (`logic -> service`, `service -> repo`, `repo -> dao`, `svc.ServiceContext`) use interfaces rather than concrete `*struct` pointers, with compile-time assertions (`var _ Iface = (*Impl)(nil)`).

## Go, GORM & Concurrency Hygiene
- [ ] Single-table DAOs use `d.db.WithContext(ctx)` and map `gorm.ErrRecordNotFound` to domain errors.
- [ ] The outer service calls `uow.Do` for multi-table writes. All DAOs share one `txDB`. Use only callback-provided repositories, return errors, never nest independent transactions or reuse repositories outside the callback.
- [ ] Zero-value GORM updates use `Select(...)` or `map[string]any`.
- [ ] No external HTTP/MQ calls exist inside DB transaction callbacks.
- [ ] No bare `go func()` in request paths; async tasks use `threading.GoSafeCtx` + `contextx.ValueOnlyFrom(ctx)` + independent timeout.
- [ ] Errors follow Handle-Once (wrapped with `%w` or logged once at the top boundary).
- [ ] All new/modified Go code comments are written in concise Chinese (explaining why/invariants, not restating code).

## Verification
- [ ] Table-driven unit tests (`t.Parallel()`, `errors.Is`/`As`, side-effect assertions, zero external DB/Redis) cover new `domain` / `service` (and stateful `repo`) logic and map 1:1 to every SDD/spec acceptance case.
- [ ] No brittle `go-sqlmock` GORM SQL assertions; real DB tests use `//go:build integration`.
- [ ] `golangci-lint run ./...` passes with zero errors.
- [ ] `go test -race -count=1 ./internal/...` passes with zero failures or data races.

# GORM & Transaction Reference (Custom Go-Zero)

Consult this reference whenever implementing or modifying `internal/dao/`, `internal/repo/`, or transactions in `internal/service/`.

## 1. Unit of Work (UoW)
- Ordinary reads and independent single writes may use regular repositories. Single-table DAOs always use `d.db.WithContext(ctx)` with the injected connection. Keep transaction handles out of `ctx`.
- The outermost service calls `uow.Do(ctx, func(repos domain.TxRepositories) error { ... })` for multi-table writes and other atomic operations. Pass the scoped repository interfaces and request `ctx` to helpers. Never use ordinary repositories, nest independent transactions or retain scoped repositories outside the callback.
- Define interfaces in `domain` and implement the UoW in `repo`. The DAO transaction adapter uses `db.WithContext(ctx).Transaction(...)` to bind every DAO to one `txDB`. Build fresh repositories from these DAOs for each callback. One UoW covers one data source.
- Return callback errors to trigger rollback. Check the error returned by `Do` before reporting success or returning an ID because commit can also fail.
- **Forbidden inside a DB transaction callback**:
  - External HTTP / RPC calls
  - Publishing synchronous MQ messages (use outbox or post-commit hooks instead)
  - Heavy CPU work (file I/O, compression, expensive crypto)

## 2. GORM Zero-Value Update Trap
GORM's `Updates(structVal)` silently skips zero values (`0`, `""`, `false`).

- **Forbidden**:
  ```go
  d.db.WithContext(ctx).Model(&model.OrderPO{}).Where("id = ?", id).Updates(&model.OrderPO{Status: 0})
  ```
- **Required** (pick one):
  ```go
  // 显式选择字段以保留零值
  d.db.WithContext(ctx).Model(&model.OrderPO{}).Where("id = ?", id).Select("status").Updates(&model.OrderPO{Status: 0})

  // 使用映射保留零值
  d.db.WithContext(ctx).Model(&model.OrderPO{}).Where("id = ?", id).Updates(map[string]any{"status": 0})
  ```

## 3. Error Mapping & Handle-Once
- In `dao`, always check `errors.Is(err, gorm.ErrRecordNotFound)` and convert it to a `domain` sentinel error (e.g. `domain.ErrOrderNotFound`).
- Never return raw `gorm.ErrRecordNotFound` or raw SQL errors to `httpx.ErrorCtx`.
- Wrap unexpected DB errors with `%w` (`fmt.Errorf("dao find order: %w", err)`). Do **not** log and also return the same error.

## 4. Query Safety & Performance
- Every list query MUST enforce `Offset` and `Limit`, with a hard server-side cap on `pageSize` (e.g. max `100`).
- Avoid `SELECT *` on wide tables; specify columns with `.Select(...)` when only a subset is needed.
- Never execute DB queries inside a `for` loop (N+1); batch with `WHERE id IN ?`.
- Always include tenant/ownership filters (`tenant_id = ?`) on multi-tenant tables.
- Never call `db.AutoMigrate(...)` in production runtime paths; all DDL changes belong in `migrations/`.

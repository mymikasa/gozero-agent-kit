# GORM 与事务开发速查（定制 Go-Zero）

在编写或修改 `internal/dao/`、`internal/repo/` 或 `internal/service/` 事务逻辑时，须严格遵守以下规范：

## 1. 上下文与事务透传
- `internal/dao/` 中的每一次 GORM 操作都**必须**以 `tx.GetDB(ctx, d.db)` 开头（严禁裸用 `d.db`，严禁在内部新建 `context.Background()`）。
- 多表写事务统一在 `internal/service/` 中通过 `txManager.Transaction(ctx, func(txCtx context.Context) error { ... })` 开启，并向下透传 `txCtx`。
- **数据库事务回调内严禁执行以下操作**：
  - 发起外部 HTTP / RPC 调用
  - 同步发送 MQ 消息（请改用本地消息表 Outbox 或事务提交后再发）
  - 重 CPU 操作（大文件 IO、压缩、高耗时加解密）

## 2. GORM 零值更新陷阱（高频 Bug）
GORM 的 `Updates(structVal)` 会静默忽略结构体中的零值字段（`0`、`""`、`false`）。

- **禁止写法**：
  ```go
  db.Model(&model.OrderPO{}).Where("id = ?", id).Updates(&model.OrderPO{Status: 0})
  ```
- **正确写法（二选一）**：
  ```go
  // 方式 A：显式 Select 指定更新列
  db.Model(&model.OrderPO{}).Where("id = ?", id).Select("status").Updates(&model.OrderPO{Status: 0})

  // 方式 B：使用 map[string]any
  db.Model(&model.OrderPO{}).Where("id = ?", id).Updates(map[string]any{"status": 0})
  ```

## 3. 错误映射与 Handle-Once 原则
- 在 `dao` 层必须使用 `errors.Is(err, gorm.ErrRecordNotFound)` 拦截未找到记录，并转为 `domain` 哨兵错误（如 `domain.ErrOrderNotFound`）。
- 严禁把原始 `gorm.ErrRecordNotFound` 或底层 SQL 报错直接透传给 `httpx.ErrorCtx`。
- 非预期数据库错误使用 `%w` 包装向上返回（`fmt.Errorf("dao find order: %w", err)`）；**禁止既打日志又向上返回同一个 error**。

## 4. 查询安全与性能红线
- 所有列表查询必须强制带 `Offset` 与 `Limit`，且服务端必须对 `pageSize` 设硬上限（例如最大 `100`）。
- 查询大宽表时避免 `SELECT *`，优先通过 `.Select(...)` 指定必要字段。
- 严禁在 `for` 循环中查库（N+1 问题），批量查询统一使用 `WHERE id IN ?`。
- 多租户业务表的所有查询和更新都必须带上租户/属主过滤条件（如 `tenant_id = ?`）。
- 严禁在生产运行路径中调用 `db.AutoMigrate(...)`，所有表结构变更必须通过 `migrations/` 管理。

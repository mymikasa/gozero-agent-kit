# 交付前自检清单

在声明任务完成前，请逐项核对以下条目：

## 脚手架与兼容性
- [ ] 若执行了 `goctl`，已核对 `routes.go`、`types/`、`servicecontext.go` 的 `git diff`，确认未误覆盖手工代码。
- [ ] 未破坏既有对外 API 响应字段的类型与业务含义。
- [ ] 未在未经确认的情况下向 `go.mod` 引入新的第三方依赖。

## 五层与三模型边界
- [ ] `handler` 仅负责 `httpx.Parse`、从 `ctx` 提取鉴权信息、调用 `logic` 及 `httpx.OkJsonCtx` / `httpx.ErrorCtx` 响应。
- [ ] `logic` 未调用其他 `logic`，也未越层调用 `repo`、`dao` 或引入 `gorm`。
- [ ] `service` 未引入 `internal/types`、`internal/dao` 或 `gorm.io/gorm`。
- [ ] `repo` 未直接操作 `gorm.io/gorm`，也未引入 `internal/types`。
- [ ] `domain` 保持纯 Go（仅依赖标准库，零 `gorm` / `go-zero` / `types` / `model` / 外层包引入）。
- [ ] `model`（PO）结构体未直接透传给 `service` 或作为 HTTP 响应返回。
- [ ] 跨层依赖（`logic -> service`、`service -> repo`、`repo -> dao`、`svc.ServiceContext`）均通过接口交互，且每个实现包含编译期断言 `var _ Iface = (*Impl)(nil)`。

## Go、GORM 与并发卫生
- [ ] 单表 DAO 统一使用 `d.db.WithContext(ctx)`，将 `gorm.ErrRecordNotFound` 映射为 `domain` 错误。
- [ ] 多表写入由最外层 Service 调用 `uow.Do`，所有参与的 DAO 绑定同一 `txDB`。只使用回调提供的仓储，错误向外返回，禁止嵌套独立事务或在回调外复用仓储。
- [ ] 涉及零值的 GORM 更新均使用了 `Select(...)` 或 `map[string]any`。
- [ ] 数据库事务回调内不存在外部 HTTP / MQ 调用。
- [ ] 请求链路中无裸 `go func()`；异步后台任务均使用 `threading.GoSafeCtx` + `contextx.ValueOnlyFrom(ctx)` + 独立超时。
- [ ] 错误处理遵循 Handle-Once（包装返回或顶层统一记日志，不重复打日志）。
- [ ] 所有新增/修改的 Go 代码注释均使用简洁中文（说明 Why 与业务约束，不复述代码字面逻辑）。

## 自动化验证
- [ ] 已为新增 `domain` / `service`（及含缓存/聚合的 `repo`）补充零外部依赖表格驱动单测（`t.Parallel()`、`errors.Is`/`As`、断言关键副作用），并与 SDD/spec 验收用例 1:1 对应。
- [ ] 未使用 `go-sqlmock` 匹配 GORM SQL；真实 DB 测试已用 `//go:build integration` 隔离。
- [ ] `golangci-lint run ./...` 零报错通过。
- [ ] `go test -race -count=1 ./internal/...` 全部通过且无数据竞争。

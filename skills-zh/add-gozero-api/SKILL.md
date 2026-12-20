---
name: add-gozero-api
description: >-
  当需要在定制化 go-zero API 服务（采用 GORM、httpx、纯 domain 内核与五层调用链
  handler -> logic -> service -> repo -> dao）中新增或修改 HTTP API 接口及业务模块时使用此技能。
  覆盖 goctl 生成与手写模式的选择及防覆写校验、五层与三模型边界落地、GORM/事务规范及验证闭环。
---

# 新增 Go-Zero API 接口（定制五层 + Domain + GORM）

> **架构唯一事实来源**：架构边界、定制 go-zero 差异与工程红线以 [.specify/memory/constitution.md](../../../.specify/memory/constitution.md) 为准。

## Step 0：识别输入规格（分级 SDD / Spec Kit 入口）

在开始规划或编码前，先确认本次任务的规格驱动模式：

- **模式 A — 精简单页 SDD**（小型需求，如 `docs/sdd/<feature>.md`）：
  - 完整阅读 SDD，严格遵循其中的 `Scaffolding Mode`、`Allowed Scope`、接口契约与 DB/事务/缓存约束；将其验收用例表的每一行直接映射为 `service_test.go` 的表格驱动用例。
- **模式 B — 完整 Spec Kit**（中大型需求，如 `specs/<feature>/`）：
  - 依次阅读 `.specify/memory/constitution.md`、`spec.md`、`plan.md` 与 `tasks.md`（如已生成）。
  - 在 `/speckit-plan` 阶段：按自底向上顺序（`model -> dao -> domain -> repo -> service -> logic -> handler -> svc`）组织技术方案，确保通过每一项 Constitution Check。
  - 在 `/speckit-implement` 阶段：按 `tasks.md` 顺序逐层编码，每完成一层并通过测试后勾选对应任务。
- **模式 C — 无规格文档的直接对话**：
  - 极小改动可直接处理，但编码前须确认所有存在歧义的业务规则（幂等策略、错误状态码、DDL 变更）。
  - 涉及多表事务或复杂状态机时，建议先用 `docs/sdd/_template.md` 补一份精简 SDD 或启动 Spec Kit 流程。

---

## Pre-Flight：先探测目标仓库现状

动手写代码前，先检查当前仓库以对齐本地约定：

1. 阅读 `go.mod`，确认真实的 module 路径与 Go 版本。
2. 定位仓库中已有的标准实现：
   - 全局错误码与 `httpx.SetErrorHandlerCtx` 映射位置
   - UoW 接口、仓储实现与 DAO 事务装配（`internal/domain`、`internal/repo`、`internal/dao`）
   - 一条现有的黄金样板链路（`handler` / `logic` / `service` / `repo` / `dao` / `domain` / `model`）
3. 确认目标模块是由 `api/*.api` + `goctl` 托管，还是手工维护（检查 `api/`、`Makefile` 及 `internal/handler/routes.go` 的最近改动）。
4. **升级确认红线**：遇到以下任一情况，**先停下来向人工确认后再动代码**：
   - 修改既有数据库表结构（DDL）或破坏已有对外 API 响应字段
   - 改动全局 `httpx` 错误处理器或鉴权中间件
   - 向 `go.mod` 引入新的第三方依赖

---

## Step 1：生成或编写接口骨架（防止 `goctl` 误覆写）

根据目标模块的维护方式，**严格二选一**：

### 分支 A — `.api` 托管模块（谨慎运行 `goctl`）
1. 在 `api/<module>.api`（由 `api/app.api` 引入）中新增或更新路由与 DTO 定义。
2. 执行项目约定的生成命令（如 `make gen-api` 或 `goctl api go ...`；若存在自定义模板目录，必须带上 `--home ./.goctl`）。
3. **强制 Diff 审计**：生成后立即检查以下文件的 `git diff`：
   - `internal/handler/routes.go`
   - `internal/types/`
   - `internal/svc/servicecontext.go`
   若发现团队手工添加的中间件、自定义路由或依赖装配被 `goctl` 意外冲掉，必须立即恢复。

### 分支 B — 手工维护模块（严禁运行 `goctl`）
1. **绝对禁止**对目标模块执行 `goctl`。
2. 手动按顺序补齐以下文件：
   - `internal/types/`：新增请求/响应 DTO 结构体（含 `json` / `form` / `path` 校验 tag）
   - `internal/handler/routes.go`：注册路由与对应中间件
   - `internal/handler/<module>/`：新增 Handler 文件
   - `internal/logic/<module>/`：新增 Logic 文件

---

## Step 2：自底向上落地五层 + Domain 内核

严格遵守单向依赖链与三模型边界：

```text
handler -> logic --(types <-> domain)--> service -> repo --(domain <-> model)--> dao
```

需要完整代码样板时查阅 [examples/create-order-flow.md](./examples/create-order-flow.md)；涉及数据库查询、更新或事务时查阅 [references/gorm-and-tx.md](./references/gorm-and-tx.md)。

按以下顺序实现：

1. **`internal/model/`（PO 数据库表模型）**
   - 定义或更新与数据库表 1:1 对应的 PO 结构体（仅含表字段与 `gorm` tag）。
   - 严禁将 `model` 结构体直接暴露给 HTTP 响应或 `service` 层签名。

2. **`internal/dao/`（单表纯 GORM 访问层）**
   - 一表一 DAO；这是业务代码中**唯一允许 import `gorm.io/gorm` 的层**。
   - 对外暴露精简接口（如 `OrderDAO`），由未导出/具体结构体实现并加编译期断言 `var _ OrderDAO = (*orderDAO)(nil)`。
   - 单表读写统一使用 `d.db.WithContext(ctx)`。事务适配器通过 GORM `Transaction` 将同一个 `txDB` 注入参与本次操作的各个 DAO，只向上暴露 DAO 接口。
   - 必须通过 `errors.Is(err, gorm.ErrRecordNotFound)` 将未找到错误映射为 `domain` 哨兵错误（如 `domain.ErrOrderNotFound`）。
   - 禁止在 `dao` 中操作 Redis、调外部接口或编写业务分支判断。

3. **`internal/domain/`（零框架依赖核心内核）**
   - 定义领域实体、值对象、纯内存业务方法（如 `CanCancel()`）、哨兵错误和仓储接口。按需定义 `UnitOfWork` 与面向当前业务的 `TxRepositories` 接口。
   - **铁律**：`internal/domain` 只能 import Go 标准库，严禁引入 `gorm`、`go-zero`、`types`、`model` 或任何外层 `internal/*` 包。

4. **`internal/repo/`（领域仓储层）**
   - 实现 `domain.*Repo` 接口（带 `var _ domain.OrderRepo = (*orderRepo)(nil)`），通过 **DAO 接口**注入下层依赖（禁止直接依赖具体 `*dao.Xxx` 结构体）。
   - 负责 `model <-> domain` 转换、Redis 缓存编排与多表数据组装。实现 `domain.UnitOfWork` 时，通过 DAO 事务接口为每次回调构造独立的事务仓储集合。
   - 禁止 import `gorm.io/gorm` 或在 `repo` 中直接写 SQL。

5. **`internal/service/`（核心业务规则与事务边界）**
   - 暴露精简服务接口（如 `OrderService`），加 `var _ OrderService = (*orderService)(nil)`。根据用例注入普通 `domain.*Repo` 或 `domain.UnitOfWork` 接口。
   - 普通查询和独立单条写入可直接用普通仓储。多表写入或其他原子操作由最外层 Service 调用 `uow.Do(ctx, ...)`。回调内只用传入的 `repos`，传递请求 `ctx` 并返回错误。禁止嵌套开启独立事务或把事务仓储带出回调。
   - **严禁**在数据库事务回调函数内发起外部 HTTP/RPC/MQ 调用。
   - 禁止 import `internal/types`、`internal/dao` 或 `gorm.io/gorm`。

6. **`internal/logic/`（API 用例适配层）**
   - 负责将 `types.Req` 转为 `domain` 入参、通过接口调用 `l.svcCtx.<XxxService>`、并将 `domain` 结果组装为 `types.Resp`。
   - **禁止**在 `logic` 内实例化或调用另一个 `logic`。
   - **禁止**跨过 `service` 直接调用 `repo`、`dao` 或操作 `gorm`。

7. **`internal/handler/`（HTTP 协议适配层）**
   - 仅负责 `httpx.Parse(r, &req)` 解析参数、从 `r.Context()` 提取鉴权/租户信息、调用 `logic`，并统一通过 `httpx.OkJsonCtx` / `httpx.ErrorCtx` 响应。
   - 禁止绕过 `httpx` 手写 `w.Write` / `json.Marshal`，禁止在 `handler` 中写业务逻辑。

8. **`internal/svc/servicecontext.go`（依赖装配）**
   - 严格按自底向上直线顺序装配：`DAO -> Repo -> Service`，且 `ServiceContext` 中以**接口类型**持有各 Service。
   - 禁止在 `ServiceContext` 中编写业务逻辑。

---

## Step 3：编写单元测试

严格遵循 [go-unit-test](../go-unit-test/SKILL.md) 单元测试规范：
1. 为新增的 `domain` 与 `service` 逻辑（及含缓存/多表组装的 `repo`）补充黑盒表格驱动单测（`package <pkg>_test`、`t.Parallel()`），将 SDD/spec 验收用例表的每一行 1:1 映射为 `t.Run` 子用例。
2. 用仓储和 `domain.UnitOfWork` 替身覆盖正常路径、非法入参、不存在/跨租户隔离、状态冲突及开启、写入、提交失败，断言回调错误和关键副作用。用集成测试验证实际提交与回滚。
3. 严禁对 `dao` 使用 `go-sqlmock` 硬匹配 GORM SQL；真实数据库测试统一通过 `//go:build integration` 隔离。

---

## Step 4：验证与交付自检

在声明任务完成前，逐项核对 [references/review-checklist.md](./references/review-checklist.md) 并执行以下命令：

```bash
golangci-lint run ./...
go test -race ./internal/...
```

验证纪律：
- 必须清零所有静态检查报错（特别是 `depguard` 越层检查、`errorlint`、`errcheck`、`contextcheck`）与竞态/单测失败。
- 严禁通过删除测试、跳过用例或弱化断言来让检查通过。
- 确认工作区无残留的无效 `goctl` 生成文件，且 `routes.go` / `types/` / `servicecontext.go` 无意外覆盖。

# 项目宪法（定制 Go-Zero API）

> **唯一事实来源（Single Source of Truth）**：本宪法定义了本仓库不可妥协的架构边界与工程红线。所有 Spec Kit 技术方案（`/speckit-plan` 的 Constitution Check）、精简单页 SDD 以及 Agent 编码实现，都**必须**严格遵守以下原则。

---

## 原则 I — 定制化 Go-Zero 工程约定
1. **仅使用 API 形态**：本服务仅使用 `go-zero` HTTP API（不使用 go-zero RPC / `.proto`）。
2. **统一走 `httpx`**：所有请求解析与响应必须使用 `httpx.Parse`、`httpx.OkJsonCtx` 与 `httpx.ErrorCtx`（配合全局 `httpx.SetErrorHandlerCtx` 错误映射）。禁止手写 `w.Write` / `json.Marshal` 绕过 `httpx`。
3. **数据访问层覆盖（仅限 GORM）**：数据库操作**统一使用 GORM**，严禁引入 `github.com/zeromicro/go-zero/core/stores/sqlx` 或使用 `goctl model`。
4. **`goctl` 防覆写红线**：本仓库允许 `.api` + `goctl` 与手工维护路由/Handler 并存。
   - 严禁对手工维护的模块执行 `goctl`。
   - 任何时候执行 `goctl` 后，必须立即审计 `git diff`（非 git 仓库则对照改动前副本，并建议尽快初始化 git），核对 `internal/handler/routes.go`、`internal/types/` 与 `internal/svc/servicecontext.go`，确保零手工代码被静默覆盖。

---

## 原则 II — 严格五层单向依赖架构
请求调用与包依赖方向必须严格自顶向下单向流动：

`handler -> logic -> service -> repo -> dao`

- **`internal/handler/`**：纯 HTTP 协议适配层（参数解析、从 `r.Context()` 提取鉴权/租户信息、调用 `logic`、`httpx` 响应）。严禁包含业务逻辑；生产代码严禁引入 `internal/domain`。
- **`internal/logic/`**：单 API 用例适配层（负责 `types <-> domain` 转换与编排 `service`）。**严禁**调用其他 `logic`，严禁直接依赖 `repo`、`dao` 或 `gorm`。
- **`internal/service/`**：核心业务规则、领域编排与**数据库事务边界**。**严禁**引入 `internal/types`、`internal/dao` 或 `gorm.io/gorm`。
- **`internal/repo/`**：领域仓储层（负责 Redis 缓存 + MySQL `dao` 多数据源编排、多表聚合组装、`domain <-> model` 转换）。**严禁**引入 `gorm.io/gorm` 或 `internal/types`。
- **`internal/dao/`**：单表纯 GORM 访问层（一表一 DAO），是业务代码中**唯一允许引入 `gorm.io/gorm` 的层**。**严禁**操作 Redis、调用外部接口或编写业务分支判断。
- **`internal/pkg/`**：共享基础设施适配器层（如 `db`、`errs`、`hasher`、`jwtx`、`mail`）。允许引入 `internal/domain` 以实现领域接口或映射领域错误；**严禁**引入 `internal/types`、`internal/model` 及五层业务包（`handler`/`logic`/`service`/`repo`/`dao`）。
- **`internal/svc/`**：纯依赖装配层（严格按 `DAO -> Repo -> Service` 自底向上直线装配），严禁包含业务逻辑。

### 层间面向接口交互原则
- 跨层调用必须尽量**依赖接口（`interface`）而非具体 `*struct` 实现**（覆盖 `logic -> service`、`service -> repo`、`repo -> dao` 及 `svc.ServiceContext` 持有字段），保证每层均可独立 Mock 单测。
- 保持接口小而内聚，禁止膨胀为巨无霸接口；领域仓储/能力接口定义在 `internal/domain/`（或调用方），`service` 与 `dao` 对外暴露清晰接口。
- 每个接口实现文件必须包含编译期实现断言：`var _ <Interface> = (*<Impl>)(nil)`。

---

## 原则 III — 纯净 Domain 内核与三模型隔离
`internal/domain/` 是被 `logic`、`service`、`repo` 共同依赖的零外部框架内核：
1. **`internal/domain/` 只能引入 Go 标准库**（严禁 import `gorm`、`go-zero`、`types`、`model` 或任何外层 `internal/*` 包）。
2. 数据模型严格拆分为三类，且仅在两个边界层做转换：
   - **`internal/types`（DTO）**：仅允许出现在 `handler` 和 `logic`。
   - **`internal/domain`（实体 / 值对象 / 领域错误 / 仓储接口）**：流转于 `logic <-> service <-> repo`（及 `internal/pkg/` 适配器）。
   - **`internal/model`（PO）**：仅允许出现在 `repo` 和 `dao`，严禁直接透传给 `service` 或作为 HTTP 响应返回。
   - *测试豁免*：测试代码（`*_test.go`）不受本条跨模型限制约束（例如 handler 单测向 `ServiceContext` 注入 Stub Service 时需按 service 契约使用 `domain` 类型）。

---

## 原则 IV — 数据一致性、GORM 安全与事务边界
1. **工作单元（Unit of Work，UoW）**：在 `domain` 定义 `UnitOfWork.Do(ctx, fn)` 和按业务范围划分的 `TxRepositories` 接口。`repo` 实现工作单元，通过 DAO 事务接口取得绑定同一 `txDB` 的单表 DAO，并为每次回调新建仓储。只有 DAO 层操作 GORM 事务。所有单表操作统一使用 `d.db.WithContext(ctx)`，禁止通过 `context` 传递事务对象。
2. **事务边界**：普通查询和独立单条写入可直接使用普通仓储。多表写入及其他要求原子性的操作必须由最外层 `service` 调用 `uow.Do(ctx, ...)`。回调中只使用传入的仓储，向下传递请求 `ctx`，遇错返回。仅在 `Do` 成功后返回业务成功结果。禁止嵌套开启独立事务、在回调外使用事务仓储或 DAO、在事务中进行外部 HTTP/RPC 调用、发布 MQ 消息或执行重 CPU 任务。
3. **零值更新安全**：更新可能包含零值（`0`、`false`、`""`）的结构体字段时，必须使用 `.Select(...).Updates(...)` 或 `map[string]any`。
4. **错误映射**：`dao` 层必须通过 `errors.Is(err, gorm.ErrRecordNotFound)` 将未找到错误映射为 `domain` 哨兵错误；严禁把原始 SQL/GORM 报错泄露给前端。
5. **查询与表结构安全**：
   - 所有列表查询必须强制带 `Offset`/`Limit` 并对 `pageSize` 设服务端上限。
   - 严禁循环内查库（N+1）；多租户表查询必须带 `tenant_id` 过滤。
   - 严禁在生产代码中调用 `AutoMigrate`；严禁修改已合并到主干的历史 `migrations/` 脚本。

---

## 原则 V — 错误处理、上下文、并发与注释规范
1. **Handle Once 原则**：同一个 `error` 要么用 `fmt.Errorf("...: %w", err)` 包装向上返回，要么在最顶层统一记录日志，**严禁既打日志又返回**。
2. **错误判断**：统一使用 `errors.Is` / `errors.As`，禁止直接 `==` 或字符串匹配。
3. **Context 规范**：禁止在 `logic`/`service`/`repo`/`dao` 内部新建 `context.Background()` 或 `context.TODO()`。需要保留链路追踪的异步后台任务必须使用 `contextx.ValueOnlyFrom(ctx)` 并设置独立超时与 `defer cancel()`。
4. **安全并发**：请求链路中禁止起裸 `go func()`；异步后台任务必须使用 `threading.GoSafeCtx(ctx, ...)`，并发扇出聚合使用 `mr.Finish` 或 `errgroup.WithContext` + `SetLimit`。
5. **代码注释统一使用中文**：所有新增或修改的 Go 代码注释（导出类型/接口/函数说明及非显而易见的业务约束）必须使用**简洁中文**，重点说明“为什么（Why）”与边界条件，不复述代码字面逻辑。
   - 测试文件（`*_test.go`）同样适用。
   - `goctl` 文件头与 `// Code generated ... DO NOT EDIT.` 标记必须保留英文原文，避免影响工具链与 Linter 识别生成文件。
   - 运行时错误文案、日志文本与测试用例名不属于注释，不受本条约束。

---

## 原则 VI — 单元测试规范与确定性验收门禁
任何功能或修复在以下测试与静态门禁全部通过前均不算完成：
1. **分层测试策略**：
   - `internal/domain/` 与 `internal/service/` **必须**配套零 IO 单元测试（优先黑盒 `package <pkg>_test`、开启 `t.Parallel()`、基于接口 Stub/Mock、同时断言返回值与关键副作用、用 `errors.Is`/`errors.As` 断言错误）。
   - `internal/repo/` 涉及 Redis 缓存或多表组装时必须通过 Stub `dao` 接口补单测；`internal/handler/` 协议校验使用 `net/http/httptest`。
   - `internal/dao/` **严禁使用 `go-sqlmock` 硬匹配 GORM SQL**；真实 SQL、唯一索引与并发锁测试统一以 `//go:build integration` 隔离。
2. **零外部依赖与竞态零容忍**：默认 `go test -race -count=1 ./internal/...` 必须在无外部 MySQL/Redis/网络依赖下全部通过且零数据竞争。“零 IO”指不依赖外部进程或服务；进程内回环监听（如 `httptest`、进程内假 SMTP 服务器）属于允许范围。
3. **静态门禁**：`golangci-lint run ./...` 必须覆盖带 `integration` 标签的测试文件（通过在 `.golangci.yml` 配置 `run.build-tags: [integration]` 或显式传入 `--build-tags integration`），且零报错通过（强制启用 `depguard`、`errorlint`、`errcheck`、`contextcheck`、`bodyclose`、`sqlclosecheck`、`gosec`、`paralleltest`、`nolintlint`、`forbidigo`、`thelper`）。
4. **测试完整性**：严禁通过删除测试、`t.Skip()` 或弱化断言来让检查通过；SDD/spec 验收用例表的每一行必须 1:1 映射为 `t.Run` 子用例。

---

## 原则 VII — 分级 SDD 工作流
按需求复杂度匹配规格粒度：
- **小型需求 / 单接口 / 局部改动**：使用精简单页 SDD（复制 `docs/sdd/_template.md` 编写）+ `add-gozero-api` Skill 直接落地。
- **中大型需求**（新业务模块、多表事务、复杂状态机、需团队技术评审）：走完整 **Spec Kit** 流水线（`specify -> clarify -> plan -> tasks -> implement`），在 `plan` 阶段接受本宪法合规检查，并配合 `add-gozero-api` Skill 落地实现。

---

## 原则 VIII — 容器化与 Docker Compose 卫生规范
1. **可复现多阶段构建**：`Dockerfile` 必须使用多阶段构建并锁定**含 patch 的完整镜像版本号**（严禁 `:latest`），与 `go.mod` 的 Go 版本对齐且使用前确认该 tag 存在；先拷贝 `go.mod`/`go.sum` 利用依赖缓存层，再以 `CGO_ENABLED=0 -trimpath -ldflags="-s -w"` 编译静态二进制。
2. **安全极简运行时与时区一致**：运行阶段必须包含 `ca-certificates` 与 `tzdata`，以非 root 用户运行，维护 `.dockerignore` 排除 `.git`、`.env*` 与含密钥的 `etc/`，并使用 JSON exec 形式 `ENTRYPOINT` 确保正常响应 `SIGTERM` 优雅停机。应用容器 `TZ`、MySQL 容器 `TZ` 与 DSN 的 `loc` 必须保持同一时区。
3. **严禁打包/硬编码密钥与 `conf.UseEnv()`**：生产密钥与真实密码绝不允许打包进镜像或硬编码进 Compose 文件，统一通过运行时只读挂载和环境变量注入（仓库仅提交 `.env.example`，`.env` 加入 `.gitignore`）。go-zero 配置文件中的 `${VAR}` 占位需传入 `conf.UseEnv()` 才会展开；含 `$` 的密钥必须经环境变量注入，不可直接写在 YAML 正文中。
4. **Compose v2、独立项目名与全链路健康检查**：省略废弃顶层 `version:`；同目录下的多个 Compose 文件必须声明不同的顶层 `name:` 防止服务互相重建。所有有状态依赖与**应用服务本身**都必须配置 `healthcheck`（应用无 HTTP 探活接口时使用 Alpine 自带 `nc -z 127.0.0.1 <端口>`，禁止为此安装 `curl`），并开启日志轮转；应用服务必须通过 `depends_on: condition: service_healthy` 依赖就绪状态。

---

## 治理与升级确认红线
遇到以下变更必须先暂停并获得人工明确确认：
- 修改既有数据库表结构（DDL）或破坏已有对外 API 响应契约
- 修改全局鉴权中间件或全局 `httpx` 错误处理器
- 向 `go.mod` 添加新的第三方依赖
- 修改规范与门禁文件（`constitution.md`、`AGENTS.md`、`.agents/skills/*`、`.golangci.yml`）
- 修改 `Makefile` 的验证门禁目标（`check`、`lint`、`test`、`vet`）

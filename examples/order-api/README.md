# 示例模块 order-api

把套件自带的黄金样板（中英文 `add-gozero-api/examples/create-order-flow.md` 中的 13 个 Go 代码块）
变成一个独立、可编译、可测试的 Go module，用来证明 **“样板能通过套件自己的门禁”**。
它不是业务项目模板，也没有可运行的 `main`，用于验证分层、事务和样板一致性。

## 怎么跑

```bash
cd examples/order-api
make check       # 与安装到业务仓库的门禁一致：vet + lint + test，样板与胶水代码必须零报错
make test-integration  # 独立 SQLite 测试库，验证 UoW 提交和回滚
make kit-check   # 换成套件根目录 Makefile 的 check 原样再跑一遍（上面的 check 只是它的镜像）
make gate-check  # 门禁自检：故意越界的夹具必须被报出，示例必须与套件的配置、样板保持一致
```

需要 Go（不低于 `go.mod` 的 `go` 指令）、golangci-lint v2（2.16 系列验证通过）、GNU make；
`-race` 还需要本机有 C 编译器。GitHub Actions 在 push 与 pull request 上自动执行这四条命令
（`.github/workflows/ci.yml`）。

## 工作单元（Unit of Work）

创建订单时，Service 在校验后调用 `uow.Do`。Repo 通过 `dao.OrderTransaction` 取得绑定同一个 `txDB` 的两个 DAO，用它们构造回调专用的 `repos.Order()`。明细写入失败会回滚主表，提交失败时 Service 不返回订单号。普通查询可直接用默认数据库连接构造 DAO 和 Repo。

`make test-integration` 需要 CGO 和 C 编译器。每个测试使用独立的临时 SQLite 文件，覆盖提交后读取、租户隔离、明细失败回滚、事务内读取和回调报错后两表回滚。无需启动 Docker 或配置业务数据库。

## 目录结构

```text
examples/order-api/
├── .golangci.yml      # 由套件根目录 .golangci.yml 替换 <your-module> 生成，与安装器写入业务仓库的内容逐字一致
├── Makefile           # vet / lint / test / check 与套件根目录 Makefile 的同名目标保持一致，另有 config-sync、kit-check、gate-check
├── go.mod / go.sum    # 独立 module，SQLite 驱动仅用于 integration 测试
├── internal/          # 样板代码 + 胶水代码 + 门禁夹具（见下）
└── gatecheck/         # 门禁自检测试，带 go:build gatecheck 标签，不参与默认构建
```

## 哪些是样板，哪些是胶水

- **样板**：13 个代码块按出现顺序落到 13 个文件上，其中 12 个整文件逐字取自样板
  （`<module>` 替换为 module 路径），`internal/svc/servicecontext.go` 取自样板片段
  （`ServiceContext` 结构体与 3 行装配语句）。
- **胶水和补充测试**（示例专用，不随样板安装）：

| 文件 | 补的是什么 |
| :--- | :--- |
| `internal/types/order.go` | `CreateOrderReq` / `CreateOrderResp` 等 HTTP DTO |
| `internal/handler/order/auth.go` | Handler 调用的 `extractAuth` 及配套的 `WithAuth` |
| `internal/config/config.go` | 样板里 `Config config.Config` 所指的 `config` 包（goctl 约定下项目自带的 `internal/config`） |
| `internal/svc/servicecontext.go` | 片段之外的包声明、import 与 `NewServiceContext` 函数外壳 |
| `internal/handler/order/create_order_handler_test.go`、`internal/svc/servicecontext_test.go` | 上面几处胶水的单测 |
| `internal/repo/unit_of_work_test.go` | 用 DAO 替身验证事务仓储组装、明细关联和错误传递 |
| `internal/svc/unit_of_work_integration_test.go` | 使用真实 SQLite 数据库验证事务行为 |

## `make gate-check` 验证什么

自检测试位于 `gatecheck/`，回答四个问题，任何一个答案是否定的，“示例通过了门禁”都不再说明问题：

1. **样板一致**：中英文样板代码块相同，示例文件与样板代码块逐字相同（片段按行校验），且 `internal/` 下除样板、
   登记在册的胶水和夹具外没有别的文件 —— 改了样板忘了同步示例（或反过来）会报。
2. **配置一致**：示例的 `.golangci.yml` 等于“套件根目录配置 + 安装器的替换规则”的结果 —— 改了套件配置忘记 `make config-sync` 会报。
3. **越界必报**：套件配置里的每一条 depguard deny 项、以及 forbidigo / paralleltest / thelper / nolintlint
   都必须命中对应的夹具；新增 deny 项却没有夹具会报。
4. **合规零报错**：除了夹具，示例中的任何文件都不允许出现 lint 问题。

夹具统一放在 `internal/<layer>/gatecheck/` 下并带 `go:build gatecheck` 标签 —— 必须落在被测规则的
路径通配内才会触发，又不参与默认构建。**夹具是故意越界的反例，严禁模仿或复制到业务代码。**

| 夹具 | 证明会报的规则 |
| :--- | :--- |
| `internal/handler/gatecheck/handler_layer.go` | depguard `handler-layer`（service / repo / dao / model / gorm） |
| `internal/handler/gatecheck/handler_domain.go` | depguard `handler-domain`（handler 生产代码不得 import domain） |
| `internal/logic/gatecheck/logic_layer.go` | depguard `logic-layer` |
| `internal/service/gatecheck/service_layer.go` | depguard `service-layer` |
| `internal/repo/gatecheck/repo_layer.go` | depguard `repo-layer` |
| `internal/dao/gatecheck/dao_layer.go` | depguard `dao-layer` |
| `internal/dao/gatecheck/forbid_sqlx.go` | depguard `forbid-sqlx` |
| `internal/domain/gatecheck/domain_layer.go` | depguard `domain-layer`（含 go-zero 子包的前缀匹配） |
| `internal/pkg/gatecheck/pkg_layer.go` | depguard `pkg-layer` |
| `internal/service/gatecheck/context_background.go` | forbidigo（业务层禁止 `context.Background()` / `TODO()`） |
| `internal/service/gatecheck/parallel_test.go` | paralleltest |
| `internal/service/gatecheck/helper_test.go` | thelper |
| `internal/service/gatecheck/nolint_test.go` | nolintlint（`require-specific` 与 `require-explanation`） |

## 改套件之后

- 改了套件根目录的 `.golangci.yml`：在本目录执行 `make config-sync`，再按需增补夹具。
- 改了套件根目录 `Makefile` 的门禁目标（`vet` / `lint` / `test` / `check`）：把本目录 `Makefile` 里的镜像改成一致；
  两者不一致时 CI 里的 `make kit-check` 会用套件的那份直接给出答案。
- 改了样板 `create-order-flow.md`：把示例里的对应文件改成逐字一致；样板增删代码块或示例新增胶水文件时，
  同步修改 `gatecheck/sample_test.go` 里的 `sampleFiles` / `glueFiles`。

## 一处依赖上的代价

`forbid_sqlx.go` 夹具要真的 import `github.com/zeromicro/go-zero/core/stores/sqlx` 才能编译，
这让 `go.mod` 多出两个 indirect 依赖（`github.com/go-sql-driver/mysql`、`filippo.io/edwards25519`）。
它们在 `go.mod` 里只是 indirect 条目，除夹具外没有任何示例代码 import 它们，也不会进入业务仓库。
如果不接受，删除该夹具后 `go mod tidy` 即可 —— 代价是宪法里“禁止 go-zero sqlx”这条规则不再有机器验证。

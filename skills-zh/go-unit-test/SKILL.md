---
name: go-unit-test
description: >-
  当需要在定制化 go-zero API 服务（handler -> logic -> service -> repo -> dao +
  纯 domain 内核 + GORM）中编写、重构或审查单元测试时使用此技能。定义各层测试策略、
  面向接口的 Stub/Mock 规范、表格驱动与场景式用例约定、并发夹具安全、集成测试隔离及竞态校验。
---

# Go 单元测试规范（定制五层 Go-Zero + Domain + GORM）

> **权威依据**：与 [.specify/memory/constitution.md](../../../.specify/memory/constitution.md) 原则 VI 保持一致。

## 1. 分层测试策略（不盲目写脆弱 Mock）

把单元测试投入在业务风险最高的层级，把强依赖数据库的测试干净地隔离出去：

| 层级 | 优先级 | 纳入默认 `go test`？ | 测试重点与写法 |
| :--- | :--- | :--- | :--- |
| **`internal/domain/`** | **必测** | 是（零 IO） | 直接测试纯内存实体/值对象方法、状态流转规则与不变量。 |
| **`internal/service/`** | **必测（核心）** | 是（零 IO） | 用 `domain.*Repo` 和 `domain.UnitOfWork` 替身验证业务校验、越权/跨租户隔离、幂等、错误映射。断言校验失败不进入工作单元、仓储错误传出回调、提交失败不返回成功结果。真实提交与回滚用集成测试验证。 |
| **`internal/repo/`** | **有缓存/聚合时必测** | 是（零 IO） | 当存在 Redis 缓存或跨表组装时，注入 Stub `dao.*DAO` 接口（及内存/伪缓存），验证 `model <-> domain` 转换、缓存命中/未命中回填及缓存删除失败降级。 |
| **`internal/logic/`** | **转换复杂时测** | 是（零 IO） | 向 `svc.ServiceContext` 注入 Stub `service.*Service` 接口，验证 `types <-> domain` 映射与错误透传。 |
| **`internal/handler/`** | **协议层轻量测** | 是（零 IO） | 使用 `net/http/httptest`（`NewRequest` + `NewRecorder`）配合 Mock `ServiceContext`，验证 `httpx.Parse`、鉴权上下文提取、HTTP 状态码与响应 JSON。 |
| **`internal/dao/`** | **集成测试** | **否**（`//go:build integration`） | **严禁使用 `go-sqlmock` 硬匹配 GORM 生成的脆弱 SQL 字符串**。真实 SQL 查询、唯一索引冲突与乐观锁并发更新统一打 `//go:build integration` 标签，用真实测试库或容器运行。 |

> **“零 IO”说明**：指不依赖外部进程或服务；进程内回环监听（如 `httptest`、用于测试 `net/smtp` 的进程内假 SMTP 服务器）属于允许范围。

---

## 2. 单元测试编码规范

1. **优先黑盒测试包（及同包测试的 3 种合法例外）**：
   - 优先使用 `package <pkg>_test`，通过导出接口与公开方法验证行为，避免耦合内部私有实现。
   - 仅以下 3 种场景允许使用同包测试（`package <pkg>`），且**必须在测试注释中说明同包理由**：
     1. 测试未导出的纯辅助函数；
     2. 注入未导出的测试选项或落点（如自定义日志函数、随机源）；
     3. 使用未导出的 `context` key。
2. **表格驱动与场景式 `t.Run` 的适用边界**：
   - 用例形状相同（输入与期望一一对应）时，**必须采用表格驱动测试**（`tests := []struct{ ... }{ ... }` + `t.Run`）。
   - 各用例的准备步骤或断言流程差异较大时，允许使用**场景式 `t.Run`** 以保证可读性，但每个场景仍必须断言全部核心输出与关键副作用。
   - 子用例名称必须语义清晰（如 `success_cancel_pending`、`idempotent_already_canceled`、`reject_cross_tenant`）。
3. **并行、全局状态与并发夹具卫生**：
   - 纯内存单测、子用例以及可并发的集成测试统一加 `t.Parallel()`（由 `paralleltest` 门禁强制检查）。
   - 报告失败的测试辅助函数必须调用 `t.Helper()`（由 `thelper` 门禁强制检查）。
   - **严禁在测试中替换全局 `logx` writer**；被测代码应将日志落点做成可注入参数（绑定全局 `logx` 的薄适配代码不强求单测覆盖）。
   - 严禁共享可变包级全局变量，严禁依赖用例执行顺序，严禁使用 `time.Sleep` 等待协程（时间逻辑注入 `func() time.Time`，并发同步用 `chan` / `context`）。
   - **并发夹具安全**：夹具配置必须在启动协程之前完成；跨协程共享状态必须用 mutex 或 channel 保护；集成测试生成唯一键/邮箱时必须带随机后缀（不可仅靠纳秒时间戳），确保并行及重复执行互不冲突。
4. **Stub / Mock 规范**：
   - 优先使用基于接口的**轻量函数式 Stub**（参考 [create-order-flow.md](../../add-gozero-api/examples/create-order-flow.md)）或仓库唯一指定的生成工具（`mockgen` / `mockery`），禁止同一仓库混用多套 Mock 框架。
   - **必须断言关键副作用**，不能只看返回值（例如：参数校验失败或幂等命中时，必须断言写库/写流水方法**未被调用**；正常路径需断言传入 `Repo.Create` 的关键字段与状态）。
5. **错误与结果断言**：
   - 业务/领域错误判断一律使用 `errors.Is` / `errors.As`。
   - 允许使用 `strings.Contains(err.Error(), ...)` 的**仅限两类例外**：
     1. **安全脱敏断言**：验证密钥、密码或 Token 未被回显进报错文案；
     2. **启动期配置/依赖校验错误**：面向运维阅读且尚无类型化错误。
   - 新代码中凡需按规则识别的错误，必须定义为哨兵错误或类型化错误。
   - 断言所有核心输出字段与错误分支，禁止只写 `if err != nil` 敷衍了事。
6. **与 SDD / Spec Kit 1:1 映射**：
   - 当存在 SDD 或 `spec.md` 的验收用例表时，表中**每一行**都必须在 `*_test.go` 中有 1:1 对应的 `t.Run` 子用例。
   - 无规格表时，至少覆盖：**正常主路径**、**非法入参**、**不存在/跨租户隔离**、**非法状态/并发冲突**、**下游依赖报错回滚**。

---

## 3. 严禁的反模式（红线）

- **严禁**在默认 `go test ./internal/...` 中依赖真实 MySQL、Redis 或外部网络。
- **严禁**使用 `go-sqlmock` 正则匹配 GORM 内部生成的 SQL 语句。
- **严禁**在单测中替换全局 `logx` writer。
- **严禁**通过删除测试、添加 `t.Skip()` 或弱化断言来让失败测试通过。
- **严禁**只测 Happy Path 而忽略错误分支、越权分支与事务回滚。

---

## 4. 验证命令

默认单测与静态门禁（注意：`-race` 需要宿主机安装 C 编译器）：

```bash
go test -race -count=1 ./internal/...
golangci-lint run ./...   # 配置 run.build-tags: [integration] 后会自动一并检查集成测试文件
```

查看改动模块覆盖率（推荐）：

```bash
go test -race -count=1 -cover ./internal/domain/... ./internal/service/...
```

运行集成测试（先用 `compose.test.yaml` 启动独立测试依赖，设置项目约定的测试库/Redis 环境变量后执行）：

```bash
docker compose -f compose.test.yaml up -d
go test -tags=integration -race -count=1 ./internal/...
docker compose -f compose.test.yaml down -v
```

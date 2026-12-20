# Go-Zero API Agent Guide

> **Authoritative Rules**: All architecture boundaries, custom go-zero overrides, GORM/transaction red lines, and verification gates are defined in [.specify/memory/constitution.md](.specify/memory/constitution.md). Treat that file as the **Single Source of Truth** — do not duplicate or contradict it.

## 1. Quick Orientation
- **Stack**: Go `<按 go.mod 填写精确版本>` | `go-zero` (API only, `httpx`) | `GORM` (no `sqlx` / `goctl model`)
- **Architecture**: `handler -> logic -> service -> repo -> dao` around a zero-dependency `internal/domain/` core
- **Cross-Layer Coupling**: Every layer boundary (`logic -> service`, `service -> repo`, `repo -> dao`, `svc.ServiceContext`) interacts via **interfaces** with compile-time checks (`var _ Iface = (*Impl)(nil)`)
- **Model Boundaries**: `types` (handler/logic) | `domain` (logic/service/repo) | `model` (repo/dao)
- **Code Comments**: 所有新增/修改的 Go 代码注释统一使用简洁**中文**（解释业务约束与 Why，不复述代码逻辑）

## 2. Tiered SDD Workflow（按需求体量选择流程）

| 需求体量 | 适用场景 | 执行流程 |
| :--- | :--- | :--- |
| **小型需求** | 单接口 CRUD、字段补充、局部状态改动 | 1. 编写或读取精简单页 SDD（模板见 `docs/sdd/_template.md`）<br>2. 激活 `add-gozero-api` Skill 直接落地实现与单测 |
| **中大型需求** | 新业务模块、多表事务、复杂状态机、需技术评审 | 1. 走完整 **Spec Kit**：`/speckit-specify` → `/speckit-clarify` → `/speckit-plan` → `/speckit-tasks` → `/speckit-implement`<br>2. 在 `plan` 与 `implement` 阶段配合 `add-gozero-api` Skill 落地代码 |

## 3. Project Skills
- `.agents/skills/add-gozero-api/`: 新增/修改 Go-Zero API 接口的端到端 SOP、黄金样板、GORM/事务参考与交付自检清单。
- `.agents/skills/go-unit-test/`: Go 五层单元测试规范（分层测试策略、接口 Stub/Mock、表格驱动、禁 `sqlmock`、`//go:build integration` 隔离）。
- `.agents/skills/go-docker-compose/`: Docker 与 Docker Compose 规范（多阶段构建、非 root、优雅停机、Compose v2 健康检查与密钥隔离）。

## 4. Golden References（接入真实业务仓库后替换为实际路径）
- 标准接口全链路：`<internal/handler/order/... -> logic -> service -> repo -> dao>`
- 工作单元（UoW）参考路径见 `<internal/domain/unit_of_work.go>`、`<internal/repo/unit_of_work.go>` 和 `<internal/dao/order_transaction.go>`
- 全局 `httpx` 错误映射：`<internal/pkg/errs/httpx_error.go>`
- 历史遗留目录（**禁止模仿**）：`<如无可删除>`

## 5. Mandatory Verification Commands
优先通过 `Makefile` 统一门禁执行（无 `make` 环境时直接执行等价命令）：
```bash
make check                     # 等价于：go vet ./... && golangci-lint run ./... && go test -race -count=1 ./internal/...
```
其他常用目标：`make gen-api`（生成后审计 `git diff`）、`make test-cover`、`make test-integration`、`make docker-build`、`make compose-check`。

## 6. Escalation（先停下来确认）
- 涉及已有表 DDL 变更、既有对外 API 破坏性改动、全局鉴权/`httpx` 中间件变更、向 `go.mod` 新增第三方库，或修改规范/门禁文件（`constitution.md`、`AGENTS.md`、`.agents/skills/*`、`.golangci.yml`、`Makefile` 门禁目标）。

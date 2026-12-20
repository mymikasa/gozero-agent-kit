# SDD: <需求标题>

## 0. Meta
- **Feature**: <一句话描述需求>
- **Scaffolding Mode**: `<api/<module>.api + make gen-api | Manual>`
- **Target Module**: `<module>`
- **Scope**: <允许修改的模块/文件范围，以及明确不触碰的范围>

---

## 1. 目标与非目标
### Goals
- <核心业务目标 1>
- <核心业务目标 2>

### Non-Goals
- <明确排除的范围>

---

## 2. 接口契约（`handler` / `types` / `httpx`）
- **Endpoint**: `<METHOD> /api/v1/<path>`
- **Auth**: `<AuthMiddleware；tenant_id / user_id 从 r.Context() 提取>`

### Request (`<XxxReq>`)
| 字段 | 位置 (`path`/`query`/`json`) | Go 类型 | 校验规则 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| `<field>` | `<json>` | `<string>` | `<必填，长度 1..100>` | `<说明>` |

### Response (`<XxxResp>`)
| 字段 | JSON 字段 | Go 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| `<Field>` | `<field>` | `<int64>` | `<说明>` |

### 错误码映射（`domain` 错误 -> `httpx`）
| 业务场景 | `domain` 错误 | HTTP Status | 业务错误码 |
| :--- | :--- | :--- | :--- |
| `<资源不存在/越权>` | `domain.Err<Xxx>NotFound` | `404` | `<code>` |
| `<状态不允许>` | `domain.Err<Xxx>InvalidStatus` | `409` | `<code>` |

---

## 3. 数据变更与存储约束（`migrations` / `model` / `dao`）
- **DDL 变更**：`<无 | 新增 migrations/YYYYMMDD_<desc>.sql 并附 SQL>`
- **关键 SQL / 并发约束**：`<如条件乐观更新 WHERE ... AND status = ? 并检查 RowsAffected、分页上限、租户过滤>`

---

## 4. 领域规则、事务与缓存（`domain` / `service` / `repo`）
- **核心业务与状态流转规则**：
  - <规则 1>
  - **幂等策略**：<重复请求时返回成功还是报错？>
  - **越权/跨租户策略**：<统一返回 404 NotFound 还是 403？>
- **事务边界（`service`）**：<普通仓储可独立执行的操作 / 哪些操作必须在同一 `uow.Do` 回调中执行，需提供哪些事务仓储>
- **缓存策略（`repo`）**：<无缓存 / Cache-Aside / 写后删 key 及失败降级策略>

---

## 5. 验收用例（映射为 `service_test.go` 表格驱动单测）
| 用例名 | 前置状态 / 输入 | 预期结果 / 错误 | 副作用断言 |
| :--- | :--- | :--- | :--- |
| `success_<case>` | <输入与初始状态> | <期望返回> | <DB/缓存副作用> |
| `idempotent_<case>` | <重复调用状态> | <期望返回> | <不重复写入> |
| `reject_<invalid_state>` | <非法状态> | `domain.Err<...>` | <无写操作> |
| `reject_not_found_or_cross_tenant` | <不存在或跨租户> | `domain.Err<...>NotFound` | <无写操作> |

---

## 6. Definition of Done
- [ ] 完成接口、存储变更、核心逻辑与依赖装配。
- [ ] 第 5 节验收用例全部覆盖并通过 `go test -race ./internal/...`。
- [ ] `golangci-lint run ./...` 零报错通过。

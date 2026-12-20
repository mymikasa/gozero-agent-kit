# SDD: 用户注册与登录接口（邮箱 + 密码 + JWT）

## 0. Meta
- **Feature**: 提供用户邮箱注册与密码登录（签发 JWT Access Token）能力
- **Scaffolding Mode**: `api/auth.api` + `make gen-api`（若目标仓库为手写模式则采用 `Manual`）
- **Target Module**: `auth` / `user`
- **Scope**: 仅新增 `api/auth.api`、`migrations/` 及 `auth`/`user` 相关接口实现、领域模型、JWT/密码哈希封装与单元测试，不改动无关模块。

---

## 1. 目标与非目标
### Goals
- 支持新用户通过 **邮箱 + 密码 + 昵称** 注册账号，密码经 `bcrypt` 哈希后落库。
- 支持已注册且状态正常的用户通过 **邮箱 + 密码** 登录，校验通过后返回 JWT `access_token` 及过期时间。

### Non-Goals
- 不做邮箱验证码、短信验证码、图形验证码。
- 不做 Refresh Token、登出黑名单、找回密码、OAuth 第三方登录。
- 不做登录失败次数锁定与风控限流。

---

## 2. 接口契约（`handler` / `types` / `httpx`）
两个接口均为**公开接口**（不挂 `AuthMiddleware`），统一走 `httpx.Parse`、`httpx.OkJsonCtx`、`httpx.ErrorCtx`。

### 2.1 用户注册：`POST /api/v1/auth/register`

#### Request (`RegisterReq`)
| 字段 | 位置 | Go 类型 | 校验规则 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| `email` | `json` | `string` | 必填，合法邮箱格式，长度 `5..128`（入库前 `TrimSpace` + 转小写） | 登录唯一邮箱 |
| `password` | `json` | `string` | 必填，长度 `8..64`，禁止纯空白 | 明文密码（严禁打日志） |
| `nickname` | `json` | `string` | 必填，`TrimSpace` 后长度 `1..32` | 用户昵称 |

#### Response (`RegisterResp`)
| 字段 | JSON 字段 | Go 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| `UserID` | `user_id` | `int64` | 新建用户 ID |
| `Email` | `email` | `string` | 规范化（小写）后的邮箱 |
| `Nickname` | `nickname` | `string` | 用户昵称 |

---

### 2.2 用户登录：`POST /api/v1/auth/login`

#### Request (`LoginReq`)
| 字段 | 位置 | Go 类型 | 校验规则 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| `email` | `json` | `string` | 必填，合法邮箱格式（校验前 `TrimSpace` + 转小写） | 登录邮箱 |
| `password` | `json` | `string` | 必填，非空（严禁打日志） | 明文密码 |

#### Response (`LoginResp`)
| 字段 | JSON 字段 | Go 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| `UserID` | `user_id` | `int64` | 用户 ID |
| `Nickname` | `nickname` | `string` | 用户昵称 |
| `AccessToken` | `access_token` | `string` | JWT Token |
| `ExpiresAt` | `expires_at` | `int64` | 过期时间戳（Unix 秒） |

---

### 2.3 错误码映射（`domain` 错误 -> `httpx` 全局错误处理器）
| 业务场景 | `domain` 错误 | HTTP Status | 业务错误码 |
| :--- | :--- | :--- | :--- |
| 参数不合法（邮箱格式错/密码过短/昵称为空） | `domain.ErrInvalidParam` | `400` | `40001` |
| 注册时邮箱已存在（含并发唯一索引冲突） | `domain.ErrEmailAlreadyExists` | `409` | `40901` |
| 登录时用户不存在 **或** 密码错误（防账号枚举） | `domain.ErrInvalidCredentials` | `401` | `40101` |
| 登录时账号已被禁用 | `domain.ErrUserDisabled` | `403` | `40301` |

---

## 3. 数据变更与存储约束（`migrations` / `model` / `dao`）

### 3.1 新增表 `users`
新建迁移文件 `migrations/20261210_create_users.sql`：
```sql
CREATE TABLE `users` (
  `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `email` VARCHAR(128) NOT NULL,
  `nickname` VARCHAR(32) NOT NULL,
  `password_hash` VARCHAR(100) NOT NULL,
  `status` TINYINT NOT NULL DEFAULT 1 COMMENT '1:Active 2:Disabled',
  `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_email` (`email`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
```

### 3.2 `model` 与 `dao` 约束
- `internal/model/user.go`：定义 `UserPO`，字段与 `users` 表 1:1 映射。
- `internal/dao/user_dao.go`：
  - `Create(ctx, po)`：使用 `d.db.WithContext(ctx)`；若触发数据库唯一键冲突（如 `errors.Is(err, gorm.ErrDuplicatedKey)` 或 MySQL `1062`），必须映射为 `domain.ErrEmailAlreadyExists`。
  - `FindByEmail(ctx, email)`：查无记录时映射 `gorm.ErrRecordNotFound` 为 `domain.ErrUserNotFound`。

---

## 4. 领域规则、安全与编排（`domain` / `service` / `repo`）

### 4.1 领域内核（`internal/domain/user.go`，纯 Go 零外部依赖）
- 定义用户状态枚举：`UserStatusActive(1)`、`UserStatusDisabled(2)`。
- 领域方法：`func (u *User) IsActive() bool`。
- 定义接口（保持 `service` 易测、零框架依赖）：
  - `UserRepo`：`Create(ctx, user) (int64, error)`、`FindByEmail(ctx, email) (*User, error)`
  - `PasswordHasher`：`Hash(plain string) (string, error)`、`Compare(hash, plain string) error`
  - `TokenSigner`：`Sign(userID int64) (token string, expiresAt int64, err error)`

### 4.2 业务编排（`internal/service/auth_service.go`）
- **注册（`Register`）**：
  1. 规范化邮箱（`strings.ToLower(strings.TrimSpace(email))`）并校验邮箱格式、密码长度（`8..64`）、昵称非空（`1..32`）；不合法返回 `domain.ErrInvalidParam`。
  2. 先查 `userRepo.FindByEmail`：若已存在直接返回 `domain.ErrEmailAlreadyExists`（同时保留 DB 唯一索引兜底并发冲突）。
  3. 调用 `passwordHasher.Hash(password)` 生成哈希（底层实现用 `bcrypt.GenerateFromPassword(..., bcrypt.DefaultCost)`）。
  4. 调用 `userRepo.Create` 落库（默认 `Status = UserStatusActive`），返回新用户（不含 `PasswordHash`）。
- **登录（`Login`）**：
  1. 规范化邮箱并校验非空，不合法返回 `domain.ErrInvalidParam`。
  2. 调用 `userRepo.FindByEmail`：若返回 `domain.ErrUserNotFound`，**必须对外转换为 `domain.ErrInvalidCredentials`**（防止枚举已注册邮箱）。
  3. 调用 `passwordHasher.Compare(user.PasswordHash, password)`：不匹配返回 `domain.ErrInvalidCredentials`。
  4. 检查 `user.IsActive()`：若已禁用返回 `domain.ErrUserDisabled`。
  5. 调用 `tokenSigner.Sign(user.ID)` 签发 JWT（使用配置中的 `AccessSecret` 与 `AccessExpire`），返回登录结果。
- **事务与缓存**：本期各操作可独立执行，直接注入普通仓储，无需 UoW，无需引入 Redis 缓存。
- **安全红线**：任何日志、错误消息、HTTP 响应结构体中，**严禁出现明文 `password` 或 `password_hash`**。

---

## 5. 验收用例（映射为 `internal/service/auth_service_test.go` 表格驱动单测）

| 用例名 | 接口 | 前置状态 / 输入 | 预期结果 / 错误 | 关键断言 |
| :--- | :--- | :--- | :--- | :--- |
| `register_success` | Register | 合法邮箱 `"Alice@Example.com"`、8位密码、昵称 `"Alice"`，邮箱未注册 | 返回新 `UserID` 与小写邮箱 `"alice@example.com"` | 落库的 `PasswordHash` 非明文且 `Status=Active` |
| `register_duplicate_email` | Register | 邮箱已存在（或 DB 唯一索引冲突） | 返回 `domain.ErrEmailAlreadyExists` | 不写入重复用户 |
| `register_invalid_params` | Register | 非法邮箱 / 密码少于8位 / 昵称全空白 | 返回 `domain.ErrInvalidParam` | 不调用 `Hash` 与 `Create` |
| `login_success` | Login | 用户存在且 `Active`，密码匹配 | 返回 `AccessToken`、`ExpiresAt`、`UserID` | 调用 `TokenSigner.Sign(user.ID)` |
| `login_user_not_found` | Login | 邮箱未注册 | 返回 `domain.ErrInvalidCredentials`（非 `ErrUserNotFound`） | 不签发 Token |
| `login_wrong_password` | Login | 用户存在，密码不匹配 | 返回 `domain.ErrInvalidCredentials` | 不签发 Token |
| `login_disabled_user` | Login | 用户存在且密码正确，但 `Status=Disabled(2)` | 返回 `domain.ErrUserDisabled` | 不签发 Token |

---

## 6. Definition of Done
- [ ] 完成注册与登录接口、数据库迁移脚本、JWT/bcrypt 封装及依赖装配。
- [ ] 第 5 节全部 7 个验收用例覆盖进 `auth_service_test.go`，且 `go test -race ./internal/...` 全部通过。
- [ ] `golangci-lint run ./...` 零报错通过。

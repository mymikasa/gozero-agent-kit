---
name: go-docker-compose
description: >-
  当需要为定制化 go-zero API 服务（GORM + MySQL + Redis）编写、修改或审查
  Dockerfile、.dockerignore 或 Docker Compose 文件（compose.yaml / compose.test.yaml /
  docker-compose*.yml）时使用此技能。强制多阶段构建、锁定完整 patch 版本、非 root 运行、
  conf.UseEnv() 密钥注入、优雅停机 SIGTERM、Compose v2 全链路健康检查及开发/测试编排隔离。
---

# Docker 与 Docker Compose 规范（Go-Zero API）

> **权威依据**：与 [.specify/memory/constitution.md](../../../.specify/memory/constitution.md) 原则 VIII 保持一致。
> **黄金模板**：完整可复用的 `Dockerfile`、`.dockerignore` 与 `compose.yaml` 见 [examples/dockerfile-and-compose.md](./examples/dockerfile-and-compose.md)。

---

## 1. Dockerfile 规范

1. **多阶段构建与锁定完整版本号**：
   - 必须采用多阶段构建（`builder` 编译阶段 -> 极简 `runtime` 运行阶段）。
   - 所有基础镜像必须锁定**含 patch 的完整版本号**（如 `golang:1.27.5-alpine3.24`、`alpine:3.24`），与 `go.mod` 的 Go 版本对齐且使用前确认镜像仓库中存在该 tag，**严禁使用 `:latest`**。
2. **依赖层缓存优先**：
   - 必须先 `COPY go.mod go.sum ./` 并执行 `go mod download`，再 `COPY . .`，避免修改业务代码导致依赖层缓存失效。
3. **静态编译参数**：
   - 统一使用 `CGO_ENABLED=0 GOOS=linux` 以及 `-trimpath -ldflags="-s -w"` 构建静态可执行文件，支持 `TARGETOS`/`TARGETARCH` 跨架构构建。
4. **极简运行环境与时区三方对齐**：
   - 运行时镜像（`alpine` 或 `distroless`）必须安装 `ca-certificates`（HTTPS / TLS 邮件证书必需）与 `tzdata`，并显式配置 `ENV TZ=Asia/Shanghai`（或服务约定业务时区）。
   - **应用容器 `TZ`、MySQL 容器 `TZ` 与 DSN 的 `loc` 必须使用同一个时区**，避免 DATETIME 读写发生时区偏移。
   - **严禁**将 Go 编译器、源代码、`.git` 目录带入最终生产镜像。
5. **非 Root 运行与配置完全外置**：
   - 必须创建并切换到非 root 用户（如 uid `10001` 的 `appuser`）运行服务进程。
   - **严禁**把含开发/生产密钥的 `etc/` 目录或 `.env` 拷贝进镜像层；运行期配置通过卷只读挂载（`:ro`）并结合环境变量注入。
   - 若 go-zero YAML 配置含 `${VAR}` 占位符，程序入口必须使用 `conf.MustLoad(*configFile, &c, conf.UseEnv())`；含字面量 `$` 的密钥必须通过环境变量注入（不可直接写在 YAML 正文中）。
6. **优雅停机与 Exec 模式启动**：
   - 必须使用 **JSON 数组 exec 形式** `ENTRYPOINT ["/app/server", "-f", "/app/etc/app-api.yaml"]`（禁止 shell 形式 `CMD ./server ...`），确保 PID 1 直接接收 `SIGTERM` 触发 go-zero 优雅退出（退出码 `0`）。
   - 显式声明与服务一致的 `EXPOSE` 端口。
7. **必须维护 `.dockerignore`**：
   - 排除 `.git`、`.agents`、`.specify`、`docs`、`*.log`、**全部 `.env*`**、含密钥的 `etc/`、本地二进制与 IDE 目录，加速构建并杜绝密钥泄漏进构建上下文。

---

## 2. Docker Compose 规范

1. **Compose v2 语法与独立项目名**：
   - 优先使用 `compose.yaml`（集成测试独立使用 `compose.test.yaml`），**省略已废弃的顶层 `version:` 字段**。
   - 同一目录下的每个 Compose 文件**必须声明不同的顶层 `name:`**（如 `name: <app>` 与 `name: <app>-test`），防止两套编排中同名的 `mysql`/`redis` 互相覆盖重建。
2. **有状态依赖与应用服务全链路健康检查**：
   - 所有有状态依赖（`mysql`、`redis` 等）必须定义明确的 `healthcheck`（如走 TCP 的 `mysqladmin ping`、`redis-cli ping`）。
   - **应用服务（`api`）也必须配置 `healthcheck`**：若无 HTTP 探活接口，使用 Alpine 自带 `["CMD", "nc", "-z", "127.0.0.1", "<端口>"]`，禁止为此安装 `curl`。
   - 应用服务必须通过 `depends_on: <svc>: condition: service_healthy` 声明依赖。
3. **密钥与环境变量规范**：
   - 严禁在 Compose 文件中硬编码真实/生产密钥；统一使用 `${VAR:-local_dev_default}` 占位，并配套提交 `.env.example`（同时确保 `.env` 在 `.gitignore` 中）。
4. **网络、数据持久化与自动建表**：
   - 服务统一接入显式声明的独立 bridge 网络（`networks:`）。
   - 本地开发依赖数据使用命名卷（`mysql_data`、`redis_data`）持久化。
   - MySQL 只读挂载 `./migrations:/docker-entrypoint-initdb.d:ro` 实现首次初始化自动建表。
5. **共享网络命名空间（`network_mode: "service:<target>"`）注意事项**：
   - 当辅助容器（如需要共享 `127.0.0.1` 回环地址的本地 Mailpit）使用 `network_mode: "service:api"` 时，必须遵守 4 条硬约束：
     1. 辅助容器**严禁同时声明 `networks:`**（Compose 校验报错）；
     2. 辅助容器需暴露的宿主机 `ports:` 写在被依附的 `api` 服务上；
     3. **不要单独** `stop`/`start`/`restart` 被依附的 `api` 服务（否则辅助容器会失去网络，但状态仍误显 `healthy`）；
     4. 需要重建时使用 `docker compose up -d` 让双方一起重建。
6. **运维卫生与环境隔离**：
   - 必须配置日志轮转（`logging: driver: json-file`，`max-size: "10m"`，`max-file: "3"`）。
   - 本地/预发常驻服务设置 `restart: unless-stopped`；`compose.test.yaml` 使用 `tmpfs` 临时存储、错开宿主机端口且不设自动重启。

---

## 3. 交付自检清单

提交容器化改动前逐项核对：
- [ ] 仓库内**每个** Compose 文件（`compose.yaml`、`compose.test.yaml` 等）均通过 `docker compose -f <file> config -q`，零警告。
- [ ] `docker build` 构建通过，所有镜像均锁定完整版本号（无 `:latest`）。
- [ ] `.dockerignore` 已排除 `.git`、`.env*`、含密钥的 `etc/`、文档与本地编译产物，且最终镜像内不含 `etc/` 与 `.env`。
- [ ] `docker run --rm --entrypoint id <镜像>` 输出确认非 root 用户（非 `uid=0`）。
- [ ] 所有有状态依赖及 `api` 服务均配置了 `healthcheck`，且 `depends_on` 均使用 `condition: service_healthy`。
- [ ] `docker stop` 后容器退出码为 `0`（exec 形式 `ENTRYPOINT` 正常处理 `SIGTERM`）。
- [ ] `Dockerfile` 与 Compose 文件中无硬编码生产密钥或真实密码。

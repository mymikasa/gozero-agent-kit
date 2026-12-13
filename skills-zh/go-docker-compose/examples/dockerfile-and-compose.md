# 黄金模板：Dockerfile、.dockerignore 与 compose.yaml（Go-Zero API）

实际接入业务仓库时，请将服务名（`app`）、Go/Alpine 完整版本号（与 `go.mod` 对齐并确认 tag 存在）、端口（`8888`）与配置文件路径（`etc/app-api.docker.yaml`）替换为项目真实值。

---

## 1. `.dockerignore`

```dockerignore
.git
.gitignore
.agents
.specify
.golangci.yml
docs
skills-zh
etc
.env
.env.*
*.log
*.exe
*.test
coverage.out
tmp
bin
.idea
.vscode
```

---

## 2. 多阶段构建 `Dockerfile`

**不把 `etc/` 拷贝进镜像层**；运行期配置通过只读挂载（`:ro`）与环境变量注入（需配合 `conf.UseEnv()`）。

```dockerfile
# syntax=docker/dockerfile:1.7

ARG GO_VERSION=1.27.5
ARG ALPINE_VERSION=3.24

FROM golang:${GO_VERSION}-alpine${ALPINE_VERSION} AS builder

WORKDIR /src

# 先拷贝依赖文件以复用 Docker 缓存层
COPY go.mod go.sum ./
RUN go mod download

COPY . .

ARG TARGETOS=linux
ARG TARGETARCH=amd64

RUN CGO_ENABLED=0 GOOS=${TARGETOS} GOARCH=${TARGETARCH} \
    go build -trimpath -ldflags="-s -w" -o /out/server .

FROM alpine:${ALPINE_VERSION} AS runtime

# 安装 CA 证书（HTTPS / TLS 必需）与时区数据，并创建非 root 用户
RUN apk add --no-cache ca-certificates tzdata \
    && addgroup -S -g 10001 appgroup \
    && adduser -S -u 10001 -G appgroup appuser

ENV TZ=Asia/Shanghai

WORKDIR /app

COPY --from=builder --chown=appuser:appgroup /out/server /app/server

USER appuser

EXPOSE 8888

# 使用 exec 形式确保 PID 1 直接收到 SIGTERM，触发 go-zero 优雅停机
ENTRYPOINT ["/app/server", "-f", "/app/etc/app-api.yaml"]
```

---

## 3. 本地开发编排 `compose.yaml`（Compose v2）

```yaml
name: app

services:
  mysql:
    image: mysql:8.4.13
    restart: unless-stopped
    environment:
      MYSQL_ROOT_PASSWORD: ${MYSQL_ROOT_PASSWORD:-dev_root_pass}
      MYSQL_DATABASE: ${MYSQL_DATABASE:-app_db}
      MYSQL_USER: ${MYSQL_USER:-app_user}
      MYSQL_PASSWORD: ${MYSQL_PASSWORD:-dev_app_pass}
      TZ: Asia/Shanghai
    ports:
      - "${MYSQL_PORT:-3306}:3306"
    volumes:
      - mysql_data:/var/lib/mysql
      - ./migrations:/docker-entrypoint-initdb.d:ro
    healthcheck:
      test: ["CMD-SHELL", "mysqladmin ping -h 127.0.0.1 -u root -p\"$$MYSQL_ROOT_PASSWORD\""]
      interval: 5s
      timeout: 3s
      retries: 15
      start_period: 15s
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"
    networks:
      - app_net

  redis:
    image: redis:7.4.12-alpine
    restart: unless-stopped
    command: ["redis-server", "--appendonly", "yes"]
    ports:
      - "${REDIS_PORT:-6379}:6379"
    volumes:
      - redis_data:/data
    healthcheck:
      test: ["CMD", "redis-cli", "ping"]
      interval: 5s
      timeout: 3s
      retries: 10
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"
    networks:
      - app_net

  api:
    image: app:dev
    build:
      context: .
      dockerfile: Dockerfile
    restart: unless-stopped
    depends_on:
      mysql:
        condition: service_healthy
      redis:
        condition: service_healthy
    ports:
      - "${API_PORT:-8888}:8888"
    volumes:
      - ./etc/app-api.docker.yaml:/app/etc/app-api.yaml:ro
    environment:
      TZ: Asia/Shanghai
      MYSQL_USER: ${MYSQL_USER:-app_user}
      MYSQL_PASSWORD: ${MYSQL_PASSWORD:-dev_app_pass}
      MYSQL_DATABASE: ${MYSQL_DATABASE:-app_db}
    healthcheck:
      test: ["CMD", "nc", "-z", "127.0.0.1", "8888"]
      interval: 5s
      timeout: 3s
      retries: 10
      start_period: 5s
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"
    networks:
      - app_net

volumes:
  mysql_data:
  redis_data:

networks:
  app_net:
    driver: bridge
```

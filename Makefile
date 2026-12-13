# 定制 Go-Zero API 统一命令入口（接入真实仓库时只需修改顶部变量）
APP_NAME      ?= app
MAIN_FILE     ?= .
CONFIG_FILE   ?= etc/$(APP_NAME)-api.yaml
API_FILE      ?= api/app.api
GOCTL_VERSION ?= v1.11.0
GOCTL         := go run github.com/zeromicro/go-zero/tools/goctl@$(GOCTL_VERSION)
GOLANGCI_LINT ?= golangci-lint
COMPOSE_FILE  ?= compose.yaml
IMAGE_TAG     ?= $(APP_NAME):dev

.DEFAULT_GOAL := help

.PHONY: help gen-api fmt tidy run build vet lint test test-cover test-integration check \
	docker-build compose-check compose-up compose-down compose-down-v compose-logs

help: ## 显示所有可用命令
	@echo "常用开发命令："
	@echo "  make gen-api           基于 $(API_FILE) 生成 go-zero 代码（生成后务必审计 git diff）"
	@echo "  make fmt               格式化全部 Go 源码"
	@echo "  make tidy              整理 go.mod / go.sum"
	@echo "  make run               本地启动 API 服务"
	@echo "  make build             静态编译二进制至 bin/$(APP_NAME)"
	@echo ""
	@echo "测试与质量门禁："
	@echo "  make vet               运行 go vet 静态检查"
	@echo "  make lint              运行 golangci-lint（含 depguard 五层架构门禁）"
	@echo "  make test              运行零外部依赖单元测试（开启 -race 与 -count=1）"
	@echo "  make test-cover        运行 domain/service 覆盖率统计"
	@echo "  make test-integration  运行带 integration 标签的集成测试（先用 compose.test.yaml 起依赖并设置测试库环境变量）"
	@echo "  make check             总门禁：依次执行 vet + lint + test（提交与 Agent 验收必跑）"
	@echo ""
	@echo "容器与编排："
	@echo "  make docker-build      构建多阶段 Docker 镜像 ($(IMAGE_TAG))"
	@echo "  make compose-check     校验 $(COMPOSE_FILE) 语法与配置"
	@echo "  make compose-up        构建并后台启动本地 Compose 栈"
	@echo "  make compose-down      停止本地 Compose 栈（保留数据卷）"
	@echo "  make compose-down-v    停止本地 Compose 栈并删除命名数据卷"
	@echo "  make compose-logs      查看 api 容器实时日志"

# 重新生成路由与 types；已手工维护的 handler/logic/svc 若有改动，生成后必须立刻检查 git diff。
gen-api:
	$(GOCTL) api go --api $(API_FILE) --dir . --style gozero

fmt:
	gofmt -s -w .

tidy:
	go mod tidy

run:
	go run $(MAIN_FILE) -f $(CONFIG_FILE)

build:
	CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o bin/$(APP_NAME) $(MAIN_FILE)

vet:
	go vet ./...

lint:
	$(GOLANGCI_LINT) run ./...

test:
	go test -race -count=1 ./internal/...

test-cover:
	go test -race -count=1 -coverprofile=coverage.out ./internal/domain/... ./internal/service/...
	go tool cover -func=coverage.out

test-integration:
	go test -tags=integration -race -count=1 ./internal/...

# Agent 与 CI 统一验收门禁
check: vet lint test

docker-build:
	docker build -t $(IMAGE_TAG) .

compose-check:
	docker compose -f $(COMPOSE_FILE) config -q

compose-up:
	docker compose -f $(COMPOSE_FILE) up -d --build

compose-down:
	docker compose -f $(COMPOSE_FILE) down

compose-down-v:
	docker compose -f $(COMPOSE_FILE) down -v

compose-logs:
	docker compose -f $(COMPOSE_FILE) logs -f api

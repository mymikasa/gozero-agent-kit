# gozero-agent-kit 示例模块命令入口：验证套件自带的黄金样板能否通过套件自身的门禁。
# 在本目录（examples/order-api）执行；.golangci.yml 由套件根目录配置替换模块路径生成，
# 与安装器写入目标仓库的内容一致，请勿手工修改（改套件根目录配置后执行 make config-sync）。
GOLANGCI_LINT ?= golangci-lint
KIT_ROOT      := ../..
# tr 用于去掉 Windows 检出（autocrlf）时行尾的 CR，否则会被一并写进 .golangci.yml 的包前缀里。
MODULE        := $(shell tr -d '\r' 2>/dev/null < go.mod | awk '/^module[ \t]+/ {print $$2; exit}')

.DEFAULT_GOAL := help

.PHONY: help config-sync vet lint test test-integration check kit-check gate-check

help: ## 显示所有可用命令
	@echo "示例模块常用命令："
	@echo "  make config-sync   由套件根目录 .golangci.yml 重新生成本目录 .golangci.yml（与安装器同一替换规则）"
	@echo "  make vet           运行 go vet 静态检查"
	@echo "  make lint          运行 golangci-lint（与安装到业务仓库的门禁完全一致）"
	@echo "  make test          运行零外部依赖单元测试（开启 -race 与 -count=1）"
	@echo "  make test-integration   用独立 SQLite 测试库验证 UoW 提交与回滚"
	@echo "  make check         总门禁：依次执行 vet + lint + test（样板与胶水代码必须零报错）"
	@echo "  make kit-check     用套件根目录 Makefile 的 check 原样再跑一遍（上面的 check 只是它的镜像）"
	@echo "  make gate-check    门禁自检：故意越界的夹具必须被 golangci-lint 报出，且示例与套件配置、样板保持一致"

# 套件根目录 .golangci.yml 变更后执行；替换规则与 install.sh / install.ps1 写入目标仓库时一致。
config-sync:
	@test -n "$(MODULE)" || { echo "无法从 go.mod 读取 module 路径"; exit 1; }
	sed "s|<your-module>|$(MODULE)|g" $(KIT_ROOT)/.golangci.yml > .golangci.yml

vet:
	go vet ./...

lint:
	$(GOLANGCI_LINT) run ./...

test:
	go test -race -count=1 ./internal/...

test-integration:
	$(MAKE) -f $(KIT_ROOT)/Makefile test-integration

# 与套件根目录 Makefile 的 check 保持一致（vet + lint + test）
check: vet lint test

# 用套件根目录的 Makefile（即安装进业务仓库的那份）在本目录原样执行它的 check：
# 上面的 vet / lint / test / check 只是它的镜像，套件改了门禁定义而镜像没跟随时，这里会暴露。
kit-check:
	$(MAKE) -f $(KIT_ROOT)/Makefile check

# 门禁自检：带 go:build gatecheck 标签的测试与夹具不参与默认构建，只在这里被启用
gate-check:
	GOLANGCI_LINT=$(GOLANGCI_LINT) go test -tags gatecheck -count=1 ./gatecheck

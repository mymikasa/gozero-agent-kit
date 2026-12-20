# gozero-agent-kit

面向**定制化 Go-Zero API 服务**（`handler -> logic -> service -> repo -> dao` + 纯 `domain` 内核 + GORM + `httpx` + 分级 SDD/Spec Kit）的一键式 Agent 工程规范套件。

## 包含内容

- **项目宪法**：`.specify/memory/constitution.md`（中/英双语，支持 Spec Kit Constitution Check）
- **全局入口**：`AGENTS.md`（极简常驻规则 + 分级 SDD 路由表）
- **三个专业 Skills**（中/英双语）：
  - `add-gozero-api`：新增/修改 API 五层落地 SOP、黄金样板、GORM 工作单元（UoW）参考与自检清单
  - `go-unit-test`：分层测试策略、接口 Stub/Mock、并发夹具安全与集成测试隔离
  - `go-docker-compose`：多阶段构建、非 root、优雅停机、Compose v2 健康检查与密钥隔离
- **L3 确定性门禁**：`.golangci.yml`（v2 格式：9 条 `depguard` + `paralleltest` + `nolintlint` + `forbidigo` + `thelper` + `build-tags: [integration]`）与 `Makefile`
- **小型需求 SDD 模板**：`docs/sdd/_template.md`
- **可编译示例**：`examples/order-api/` —— 黄金样板拆成的独立 Go module（不随安装器进入业务仓库）；`make check` 验证样板能通过套件自身的门禁，`make gate-check` 用故意越界的夹具验证门禁确实会报
- **自检 CI**：`.github/workflows/ci.yml` —— 每次 push / pull request 自动对示例执行 `make check`、SQLite 事务集成测试和 `make gate-check` 等自检，改了样板或门禁配置而没同步时 CI 失败

---

## 第一步：发布到 GitHub（一次性操作）

在 GitHub 新建一个名为 `gozero-agent-kit` 的仓库（Public 或 Private 均可），然后在本目录执行：

```bash
git init -b main
git add .
git commit -m "chore: init gozero-agent-kit v2.0.0"
git remote add origin https://github.com/mymikasa/gozero-agent-kit.git
git push -u origin main
git tag v2.0.0 && git push --tags
```

---

## 第二步：通过 GitHub 一键安装到其他 Go-Zero 项目

### 方式 A：公开仓库超短单行安装（无需提前下载脚本）

在目标业务项目根目录直接执行（将 `mymikasa` 换成你的 GitHub 用户名/组织名）：

**Windows (PowerShell)**：
```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/mymikasa/gozero-agent-kit/v2.0.0/install.ps1))) -Target . -Repo mymikasa/gozero-agent-kit -Ref v2.0.0
```

**macOS / Linux / Git Bash**：
```bash
curl -fsSL https://raw.githubusercontent.com/mymikasa/gozero-agent-kit/v2.0.0/install.sh | bash -s -- --target . --repo mymikasa/gozero-agent-kit --ref v2.0.0
```

### 方式 B：通用单行安装（公开仓 / 私有仓均适用，复用本机 Git SSH/HTTPS 凭证）

**Windows (PowerShell)**：
```powershell
$t = Join-Path $env:TEMP "kit-$(Get-Random)"; git clone --depth 1 --branch v2.0.0 https://github.com/mymikasa/gozero-agent-kit.git $t; & "$t\install.cmd" -Target .; Remove-Item $t -Recurse -Force
```

**macOS / Linux / Git Bash**：
```bash
t=$(mktemp -d) && git clone --depth 1 --branch v2.0.0 https://github.com/mymikasa/gozero-agent-kit.git "$t" && "$t/install.sh" --target . && rm -rf "$t"
```

> 若使用 GitHub SSH（私有仓库推荐），把 URL 换成 `git@github.com:mymikasa/gozero-agent-kit.git` 即可。

> 后续升级只需在上面任意安装命令末尾追加 **`-UpgradeSkills`**（Windows）或 **`--upgrade-skills`**（Linux/macOS），即可只更新 `.specify/memory/constitution.md` 和 `.agents/skills/*`，保留项目自定义配置。

### 方式 C：测试阶段不进 Git（`-LocalOnly` / `--local-only`）

如果还在测试阶段、不想把规范和 Skill 文件提交到公司业务仓库的 Git（也不想改动团队的 `.gitignore`），在任意安装命令末尾加上 **`-LocalOnly`**（Windows）或 **`--local-only`**（macOS/Linux）：

```powershell
# Windows：安装到当前项目，同时自动把新装文件写入本地 .git/info/exclude（git status 保持完全干净）
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/mymikasa/gozero-agent-kit/v2.0.0/install.ps1))) -Target . -Repo mymikasa/gozero-agent-kit -Ref v2.0.0 -LocalOnly
```

```bash
# macOS / Linux / Git Bash
curl -fsSL https://raw.githubusercontent.com/mymikasa/gozero-agent-kit/v2.0.0/install.sh | bash -s -- --target . --repo mymikasa/gozero-agent-kit --ref v2.0.0 --local-only
```

- 原理：将本次新写入的文件路径登记到本机私有的 `.git/info/exclude`（Git 不会追踪该文件，也不会动仓库原有的 `.gitignore` 或已被追踪的 `Makefile`/`.golangci.yml`）。
- 以后测试成熟准备正式提交进 Git 时，直接删掉 `.git/info/exclude` 里的 `# >>> gozero-agent-kit (local-only)` 区块即可。

### 方式 D：本地脚本指定 GitHub 简写 (`owner/repo`) 或本地路径

```powershell
# 支持 GitHub 简写 owner/repo（自动展开为 https://github.com/owner/repo.git）
.\install.cmd -Target E:\work\my-service -Repo mymikasa/gozero-agent-kit -Ref v2.0.0

# 或直接从本地母版安装 / 预览
.\install.cmd -Target E:\work\my-service -DryRun
.\install.cmd -Target E:\work\my-service
```

---

## 安装后只需确认 2 件事

1. 脚本已自动读取目标仓库的 `go.mod` 并替换了 `.golangci.yml` 的模块路径、`AGENTS.md` 的 Go 版本和 `Makefile` 的 `APP_NAME`；只需再确认下 `Makefile` 的 `MAIN_FILE`/`CONFIG_FILE` 和 `AGENTS.md` 第 4 节的黄金样板路径。
2. 在目标仓库执行 `make check` 确认零报错即可开工。

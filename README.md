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

## 第二步：安装到其他 Go-Zero 项目

在目标业务项目根目录执行下面这一条命令（把 `mymikasa` 换成你的 GitHub 用户名/组织名，`v2.0.1` 换成要安装的版本）：

**macOS / Linux / Windows（Git Bash）**：
```bash
t="$(mktemp -d)" && git clone --depth 1 --branch v2.0.1 https://github.com/mymikasa/gozero-agent-kit.git "$t" && bash "$t/install.sh" --target . && rm -rf "$t"
```

> - Windows 在开始菜单或文件夹的右键菜单里打开 **Git Bash** 执行，它随 Git for Windows 自带。
> - 公开仓、私有仓都可以：命令用的是 `git clone`，直接复用本机 Git 的 HTTPS/SSH 凭证。用 SSH 时把 URL 换成 `git@github.com:mymikasa/gozero-agent-kit.git`。

### 测试阶段不进 Git（`--local-only`）

如果还在测试阶段、不想把规范和 Skill 文件提交到公司业务仓库的 Git（也不想改动团队的 `.gitignore`），在命令里加上 `--local-only`：

```bash
t="$(mktemp -d)" && git clone --depth 1 --branch v2.0.1 https://github.com/mymikasa/gozero-agent-kit.git "$t" && bash "$t/install.sh" --target . --local-only && rm -rf "$t"
```

- 原理：把套件管理的文件路径登记到本机私有的 `.git/info/exclude`（Git 不会追踪该文件，也不会动仓库原有的 `.gitignore` 或已被追踪的 `Makefile`/`.golangci.yml`）。登记范围是本次写入的文件，以及早先已安装、未被 Git 跟踪且内容仍与套件一致的文件；被你改过的文件不会被隐藏。
- 以后测试成熟准备正式提交进 Git 时，直接删掉 `.git/info/exclude` 里的 `# >>> gozero-agent-kit (local-only)` 区块即可。

### 常用选项

都加在 `--target .` 后面：

| 选项 | 作用 |
| :--- | :--- |
| `--upgrade-skills` | 只更新 `.specify/memory/constitution.md` 和 `.agents/skills/*`，保留项目自定义配置（后续升级用） |
| `--local-only` | 安装的同时登记到 `.git/info/exclude`（见上） |
| `--lang en` | 安装英文版的宪法与 Skill，默认是 `zh` |
| `--dry-run` | 只预览会写入哪些文件，不做任何修改 |
| `--force` | 覆盖全部套件托管的文件，不会删除你自己的 SDD 文档 |

### 从本地母版安装

把本仓库克隆或下载到本地后，直接运行其中的 `install.sh`：

```bash
./install.sh --target E:/work/my-service --dry-run   # 先预览
./install.sh --target E:/work/my-service             # 安装
./install.sh --target . --repo mymikasa/gozero-agent-kit --ref v2.0.1   # 也支持 GitHub 简写 owner/repo 或完整 Git 地址
```

---

## 安装后只需确认 2 件事

1. 脚本已自动读取目标仓库的 `go.mod` 并替换了 `.golangci.yml` 的模块路径、`AGENTS.md` 的 Go 版本和 `Makefile` 的 `APP_NAME`；只需再确认下 `Makefile` 的 `MAIN_FILE`/`CONFIG_FILE` 和 `AGENTS.md` 第 4 节的黄金样板路径。
2. 在目标仓库执行 `make check` 确认零报错即可开工。

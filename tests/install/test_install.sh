#!/usr/bin/env bash
# tests/install/test_install.sh —— install.sh 的回归用例
#
# 用法：
#   bash tests/install/test_install.sh              跑全部用例
#   bash tests/install/test_install.sh -v           额外打印每次安装器的完整输出
#   bash tests/install/test_install.sh --keep       结束后保留临时目录，便于排查
#   bash tests/install/test_install.sh -k <关键字>   只跑名称含该关键字的用例
#   选项可以组合；退出码 0 表示全部通过。
#
# 约定：
# - 完全不联网。套件源用本仓库文件的临时副本；需要 --repo 的场景传本地 git 仓库路径。
# - 每个用例的目标目录都是临时新建的 git 仓库，用完连同整个临时目录一起删除。
# - “LF 套件源”“CRLF 套件源”都是测试自己归一化出来的副本：宿主的 core.autocrlf 可能把
#   本仓库工作区变成 CRLF，用例不能依赖工作区的行尾。被测的 install.sh 取自工作区这一份，
#   只是随副本把行尾统一成 LF；管道模式那条用例直接读工作区里的文件。
# - 文件数、Updated/Skipped 的条数都从套件副本推导（当前共 12 个：共享 8、项目 4），
#   给套件增删文件时用例不用跟着改。
# - Git Bash 的 sed / awk / grep 读文件时会吞掉 CR，所以数行尾一律用 tr，比较内容用 cmp。

set -uo pipefail

KIT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
INSTALLER="$KIT_ROOT/install.sh"

usage() {
  cat <<'EOF'
Usage: bash tests/install/test_install.sh [-v] [--keep] [-k <keyword>]
  -v, --verbose       print the full output of every installer run
  --keep              keep the temporary work directory
  -k, --filter <kw>   run only the cases whose name contains <kw>
  -h, --help          show this help
EOF
}

VERBOSE=0
KEEP=0
FILTER=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -v|--verbose) VERBOSE=1; shift ;;
    --keep) KEEP=1; shift ;;
    -k|--filter)
      if [[ $# -lt 2 ]]; then echo "$1 needs a keyword" >&2; exit 2; fi
      FILTER="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

command -v git >/dev/null 2>&1 || { echo "git is required to run these tests" >&2; exit 2; }
[[ -f "$INSTALLER" ]] || { echo "installer not found: $INSTALLER" >&2; exit 2; }

# 隔离宿主的 git 配置：全局/系统级的 autocrlf、excludesFile、showUntrackedFiles 等不能影响断言
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_NOSYSTEM=1

WORK="$(mktemp -d "${TMPDIR:-/tmp}/gozero-kit-test.XXXXXXXX")"

cleanup() {
  if [[ "$KEEP" -eq 1 ]]; then
    echo "kept work dir: $WORK"
  elif [[ -n "${WORK:-}" && -d "$WORK" ]]; then
    rm -rf "$WORK"
  fi
}
trap cleanup EXIT

fixture_error() { echo "fixture error: $*" >&2; exit 2; }

# ---------- 小工具 ----------
count_bytes() { tr -cd "$1" < "$2" | wc -c | tr -d ' '; }   # $1 = 要数的字符（如 '\r'），$2 = 文件
indent() { sed 's/^/        /'; }
print_out() {
  if [[ -n "$OUT" ]]; then printf '%s\n' "$OUT" | sed 's/^/      | /'; fi
}

# git 调用统一带上的配置：行尾不转换、身份固定、不打印默认分支名的提示
gitx() {
  git -c core.autocrlf=false -c init.defaultBranch=main \
      -c user.name=kit-test -c user.email=kit-test@example.com "$@"
}

# 新建一个作为安装目标的临时 git 仓库；$2 为 go.mod 内容（空串 = 不带 go.mod）
new_target() {
  local dir="$1"
  mkdir -p "$dir"
  gitx -C "$dir" init -q
  if [[ -n "$2" ]]; then
    printf '%s\n' "$2" > "$dir/go.mod"
    gitx -C "$dir" add go.mod
    gitx -C "$dir" commit -q -m init
  fi
}

commit_all() {
  gitx -C "$1" add -A
  gitx -C "$1" commit -q -m "$2"
}

# 目标里除 .git 以外的全部文件（相对路径，每行一个，C 序）
target_files() {
  (cd "$1" && find . -path ./.git -prune -o -type f -print) | cut -c3- | LC_ALL=C sort
}

status_all() { gitx -C "$1" status --porcelain --untracked-files=all; }

# 读出 .git/info/exclude 里由套件管理的区块中的条目（每行一个，C 序）
exclude_entries() {
  awk -v s="$EXCLUDE_START" -v e="$EXCLUDE_END" '
    $0 == s { in_block = 1; next }
    $0 == e { in_block = 0; next }
    in_block && NF { print }
  ' "$1/.git/info/exclude" | LC_ALL=C sort
}

# 文件快照：不存在时为 <missing>，否则为内容（命令替换会去掉末尾换行，两边一致即可比较）
file_snapshot() {
  if [[ -e "$1" ]]; then cat "$1"; else echo "<missing>"; fi
}

# ---------- 套件副本 ----------
# 安装器会用到的套件文件：install.sh 自身，加上被安装文件的两种语言源
KIT_PATHS=(
  install.sh
  .specify/memory/constitution.md
  .specify/memory/constitution.zh.md
  .agents/skills
  skills-zh
  docs/sdd/_template.md
  AGENTS.md
  .golangci.yml
  Makefile
)
# 不属于“共享规范”的项目文件：--upgrade-skills 不覆盖它们
PROJECT_FILES=(docs/sdd/_template.md AGENTS.md .golangci.yml Makefile)

EXCLUDE_START='# >>> gozero-agent-kit (local-only)'
EXCLUDE_END='# <<< gozero-agent-kit'
SKIP_EXCLUDE_NOTE=' (modified locally or not from the kit; left visible to git)'
GO_MOD='module github.com/acme/svc

go 1.26.3'
MODULE='github.com/acme/svc'
GO_VERSION='1.26.3'

KIT_LF="$WORK/kit-lf"
KIT_CRLF="$WORK/kit-crlf"
KIT_LF_REPO="$WORK/kit-lf-repo"
KIT_CRLF_REPO="$WORK/kit-crlf-repo"

# 复制套件文件，并把行尾统一成 LF
make_kit_copy() {
  local dest="$1"
  local rel
  for rel in "${KIT_PATHS[@]}"; do
    mkdir -p "$dest/$(dirname "$rel")"
    cp -R "$KIT_ROOT/$rel" "$dest/$rel"
  done
  find "$dest" -type f -exec sed -i 's/\r$//' {} +
}

# 把副本整体转成 CRLF，模拟 core.autocrlf=true 检出的套件目录
to_crlf() {
  find "$1" -type f -exec sed -i 's/$/\r/' {} +
}

# 把套件副本做成本地 git 仓库，供 --repo 使用。.gitattributes 关掉行尾转换，
# 保证克隆出来的行尾与提交的一致（LF 仓库克隆出 LF，CRLF 仓库克隆出 CRLF）
make_kit_repo() {
  printf '* -text\n' > "$1/.gitattributes"
  gitx -C "$1" init -q
  gitx -C "$1" add -A
  gitx -C "$1" commit -q -m kit
}

make_kit_copy "$KIT_LF"
make_kit_copy "$KIT_CRLF"
to_crlf "$KIT_CRLF"
make_kit_copy "$KIT_LF_REPO"
make_kit_repo "$KIT_LF_REPO"
make_kit_copy "$KIT_CRLF_REPO"
to_crlf "$KIT_CRLF_REPO"
make_kit_repo "$KIT_CRLF_REPO"

# 自检：LF 副本没有 CR 且都以换行结尾，CRLF 副本每个换行前都恰好有一个 CR
while IFS= read -r -d '' f; do
  [[ "$(count_bytes '\r' "$f")" -eq 0 ]] || fixture_error "LF kit copy contains CR: $f"
  [[ "$(tail -c 1 "$f" | tr '\n' '.')" == "." ]] || fixture_error "kit file does not end with a newline: $f"
done < <(find "$KIT_LF" -type f -print0)
while IFS= read -r -d '' f; do
  [[ "$(count_bytes '\r' "$f")" -eq "$(count_bytes '\n' "$f")" ]] || fixture_error "CRLF kit copy is not pure CRLF: $f"
done < <(find "$KIT_CRLF" -type f -print0)

# 安装器应装进目标的文件清单（相对路径，每行一个，C 序）；$1 = zh | en
expected_files() {
  local skills_src="skills-zh"
  if [[ "$1" == "en" ]]; then skills_src=".agents/skills"; fi
  {
    printf '%s\n' '.specify/memory/constitution.md' "${PROJECT_FILES[@]}"
    (cd "$KIT_LF/$skills_src" && find . -type f -print) | cut -c3- | sed 's|^|.agents/skills/|'
  } | LC_ALL=C sort
}

# 清单里去掉某个文件
expected_except() {
  expected_files "$1" | awk -v x="$2" '$0 != x'
}

# 目标里应有的文件：go.mod + 套件清单（C 序）；$1 = zh | en
expected_target_files() {
  { echo 'go.mod'; expected_files "${1:-zh}"; } | LC_ALL=C sort
}

N="$(expected_files zh | wc -l | tr -d ' ')"
PROJECT_N=${#PROJECT_FILES[@]}
SHARED_N=$((N - PROJECT_N))
[[ "$(expected_files zh)" == "$(expected_files en)" ]] || fixture_error "zh and en kit sources would install different file sets"

# 用例自己按安装约定算出的“渲染文件”应有内容，永远取自 LF 副本。
# $1=文件名  $2=module  $3=go 版本  $4=APP_NAME；留空的值表示保留占位符
render_ref() {
  local rules=()
  case "$1" in
    AGENTS.md)     if [[ -n "$3" ]]; then rules+=('s|Go `<[^>]*>`|Go `'"$3"'`|'); fi ;;
    .golangci.yml) if [[ -n "$2" ]]; then rules+=("s|<your-module>|$2|g"); fi ;;
    Makefile)      if [[ -n "$4" ]]; then rules+=("s|^APP_NAME      ?= app$|APP_NAME      ?= $4|"); fi ;;
  esac
  if [[ "${#rules[@]}" -eq 0 ]]; then cat "$KIT_LF/$1"; else sed "${rules[@]}" "$KIT_LF/$1"; fi
}

# ---------- 断言：失败时打印期望与实际并返回 1，用例体在 set -e 下随即结束 ----------
line_count() {   # $1=line（整行相等）或 contains（包含子串）  $2=要找的文本  $3=被查文本
  printf '%s\n' "$3" | awk -v mode="$1" -v needle="$2" '
    (mode == "line" && $0 == needle) || (mode == "contains" && index($0, needle)) { c++ }
    END { print c + 0 }'
}

assert_eq() {   # $1=期望  $2=实际  $3=说明
  if [[ "$1" != "$2" ]]; then
    echo "    FAIL (line ${BASH_LINENO[0]}): $3"
    echo "      expected:"; printf '%s\n' "$1" | indent
    echo "      actual:";   printf '%s\n' "$2" | indent
    return 1
  fi
}

assert_match() {   # $1=正则  $2=文本  $3=说明
  if [[ ! "$2" =~ $1 ]]; then
    echo "    FAIL (line ${BASH_LINENO[0]}): $3"
    echo "      expected to match: $1"
    echo "      actual:"; printf '%s\n' "$2" | indent
    return 1
  fi
}

assert_no_match() {   # $1=正则  $2=文本  $3=说明
  if [[ "$2" =~ $1 ]]; then
    echo "    FAIL (line ${BASH_LINENO[0]}): $3"
    echo "      expected NOT to match: $1"
    echo "      actual:"; printf '%s\n' "$2" | indent
    return 1
  fi
}

assert_has_line() {   # $1=整行  $2=被查文本  $3=说明
  assert_eq 1 "$(line_count line "$1" "$2")" "$3 (expected exactly one line: $1)"
}

# 被查文本里恰好有一行匹配正则。bash 的 =~ 只把 ^ / $ 当成整段文本的首尾，不能按行锚定
assert_line_match() {   # $1=正则  $2=被查文本  $3=说明
  local n=0
  local line
  while IFS= read -r line; do
    if [[ "$line" =~ $1 ]]; then n=$((n + 1)); fi
  done <<< "$2"
  assert_eq 1 "$n" "$3 (expected exactly one line matching: $1)"
}

assert_line_count() {   # $1=期望条数  $2=子串  $3=被查文本  $4=说明
  assert_eq "$1" "$(line_count contains "$2" "$3")" "$4 (lines containing: $2)"
}

assert_stats() {   # $1=Added  $2=Updated  $3=Skipped
  assert_has_line "Done! Added: $1, Updated: $2, Skipped: $3" "$OUT" "stats line"
}

assert_file_eq() {   # $1=期望文件  $2=实际文件  $3=说明（逐字节相同）
  if ! cmp -s "$1" "$2"; then
    echo "    FAIL (line ${BASH_LINENO[0]}): $3"
    echo "      diff (expected vs actual):"
    { diff "$1" "$2" || true; } | indent
    return 1
  fi
}

assert_file_has_line() {   # $1=整行  $2=文件  $3=说明
  if ! grep -qxF -- "$1" "$2"; then
    echo "    FAIL (line ${BASH_LINENO[0]}): $3"
    echo "      missing line in $2: $1"
    return 1
  fi
}

# 文件里没有 CR（安装器写出的 Makefile 等必须是 LF）
assert_lf_only() {   # $1=文件  $2=说明
  local n
  n="$(count_bytes '\r' "$1")"
  if [[ "$n" -ne 0 ]]; then
    echo "    FAIL (line ${BASH_LINENO[0]}): $2 ($n CR bytes found in $1)"
    return 1
  fi
}

# 目标里的“渲染文件”与参考内容逐字节一致；参考内容取自 LF 副本，
# 所以这条断言同时保证 CRLF 套件源渲染出的结果与 LF 源完全相同
assert_rendered() {   # $1=目标里的文件  $2=文件名  $3=module  $4=go 版本  $5=APP_NAME
  if ! cmp -s <(render_ref "$2" "$3" "$4" "$5") "$1"; then
    echo "    FAIL (line ${BASH_LINENO[0]}): $1 is not the expected rendering of $2 (module=$3, go=$4, app=$5)"
    { diff <(render_ref "$2" "$3" "$4" "$5") "$1" || true; } | indent
    return 1
  fi
}

assert_status() {   # $1=期望的 status 输出（每行一个条目）  $2=目标仓库
  assert_eq "$1" "$(status_all "$2")" "git status --porcelain (untracked files expanded)"
}

assert_status_empty() {   # $1=目标仓库
  assert_eq "" "$(status_all "$1")" "git status --porcelain should be empty"
}

# ---------- 调用安装器 ----------
# 命令的 stdout+stderr 进 OUT、退出码进 RC；期待非零退出码的用例也不会因此中断
run_cmd() {   # $1=stdin 文件（空串 = 不重定向）；其余参数 = 命令
  local stdin_file="$1"
  shift
  local rc=0
  if [[ -n "$stdin_file" ]]; then
    OUT="$("$@" < "$stdin_file" 2>&1)" || rc=$?
  else
    OUT="$("$@" 2>&1)" || rc=$?
  fi
  RC=$rc
  if [[ "$VERBOSE" -eq 1 ]]; then print_out; fi
}

# 走脚本路径的安装（最常见的方式）：从 LF 套件副本运行
run_installer() {
  run_cmd "" "$KIT_LF/install.sh" "$@"
}

# 从安装器输出里取出形如 "  [ACTION] <path>" 的 path（C 序排序）；
# .git/info/exclude 那一行是安装器自己的提示，不算文件
action_paths() {   # $1=ACTION
  printf '%s\n' "$OUT" | awk -v a="  [$1] " '
    index($0, a) == 1 { p = substr($0, length(a) + 1); if (p !~ /^\.git\/info\/exclude /) print p }' | LC_ALL=C sort
}

# 被测安装器刚才的输出（用例失败时自动打印，便于定位）
on_case_exit() {
  local rc=$?
  if [[ "$rc" -ne 0 && "$VERBOSE" -eq 0 && -n "${OUT:-}" ]]; then
    echo "    last installer output (exit code ${RC:-?}):"
    print_out
  fi
}

# ---------- 用例框架 ----------
PASS=0
FAIL=0
FAILED=''

# 用例体在子 shell 里以 set -e 运行：任何断言失败都立即结束该用例
run_case() {   # $1=名称  $2=用例函数
  local name="$1"
  local rc=0
  if [[ -n "$FILTER" && "$name" != *"$FILTER"* ]]; then return; fi
  echo "--- $name"
  # 不能写成 "( ... ) || rc=$?"：这样子 shell 成了 || 列表的一部分，里面的 set -e 会被忽略。
  (
    set -euo pipefail
    trap on_case_exit EXIT
    "$2"
  )
  rc=$?
  if [[ "$rc" -eq 0 ]]; then
    PASS=$((PASS + 1))
    echo "    ok"
  else
    FAIL=$((FAIL + 1))
    FAILED="$FAILED
  - $name"
    echo "    FAILED"
  fi
}

# ---------- 用例 ----------
# 某个套件副本里 Skills 源目录下的文件（相对路径，每行一个，C 序）
skill_files() {
  (cd "$1" && find . -type f -print) | cut -c3- | LC_ALL=C sort
}

# 共享规范的文件清单（宪法 + Skills），每行一个，C 序
shared_files() {
  {
    echo '.specify/memory/constitution.md'
    skill_files "$KIT_LF/skills-zh" | sed 's|^|.agents/skills/|'
  } | LC_ALL=C sort
}

# 原样拷贝的文件（宪法、Skills、SDD 模板）与 LF 套件源逐字节一致；$1=目标  $2=套件源  $3=模块名。
# CRLF 套件源的用例也拿 LF 源来比：安装器写出的文件一律是 LF，源里的 CR 不能带进目标
assert_copied_verbatim() {
  local rel
  assert_file_eq "$2/.specify/memory/constitution.zh.md" "$1/.specify/memory/constitution.md" "$3 constitution.md is the zh source, copied verbatim"
  assert_file_eq "$2/docs/sdd/_template.md" "$1/docs/sdd/_template.md" "$3 docs/sdd/_template.md copied verbatim"
  while IFS= read -r rel; do
    assert_file_eq "$2/skills-zh/$rel" "$1/.agents/skills/$rel" "$3 .agents/skills/$rel copied verbatim"
  done < <(skill_files "$2/skills-zh")
}

# 带 go.mod 新装后的三处替换：AGENTS.md 的 Go 版本、.golangci.yml 的模块路径、Makefile 的 APP_NAME
assert_substituted() {   # $1=目标  $2=模块名
  assert_rendered "$1/AGENTS.md" AGENTS.md "$MODULE" "$GO_VERSION" svc
  assert_rendered "$1/.golangci.yml" .golangci.yml "$MODULE" "$GO_VERSION" svc
  assert_rendered "$1/Makefile" Makefile "$MODULE" "$GO_VERSION" svc
  assert_match 'Go `1.26.3`' "$(cat "$1/AGENTS.md")" "$2 AGENTS.md Stack line carries the go.mod version"
  assert_no_match '<your-module>' "$(cat "$1/.golangci.yml")" "$2 .golangci.yml has no <your-module> left"
  assert_file_has_line 'APP_NAME      ?= svc' "$1/Makefile" "$2 Makefile APP_NAME line"
  assert_lf_only "$1/Makefile" "$2 Makefile is written with LF line endings"
}

# 01 带 go.mod 新装：N 个文件；三处替换生效；其余文件原样拷贝
case_01_fresh_with_gomod() {
  local t="$WORK/01-fresh-gomod/target"
  new_target "$t" "$GO_MOD"

  run_installer --target "$t"
  assert_eq 0 "$RC" "installer exit code"
  assert_stats "$N" 0 0
  assert_line_count "$N" "[ADD] " "$OUT" "[ADD] lines"
  assert_line_count 0 "[SKIP" "$OUT" "[SKIP] / [SKIP-EXCLUDE] lines"
  assert_no_match 'Tip: go.mod was not found' "$OUT" "no missing-go.mod hint"

  assert_eq "$(expected_target_files zh)" "$(target_files "$t")" "files in target"
  assert_substituted "$t" "fresh install"
  assert_copied_verbatim "$t" "$KIT_LF" "fresh install"
}

# 02 不带 go.mod 新装：占位符保留并打印提示，APP_NAME 取目录名
case_02_fresh_without_gomod() {
  local t="$WORK/02-fresh-nogomod/ordersvc"
  new_target "$t" ""

  run_installer --target "$t"
  assert_eq 0 "$RC" "installer exit code"
  assert_stats "$N" 0 0
  assert_eq "$(expected_files zh)" "$(target_files "$t")" "files in target"

  assert_rendered "$t/AGENTS.md" AGENTS.md "" "" ""
  assert_rendered "$t/.golangci.yml" .golangci.yml "" "" ""
  assert_rendered "$t/Makefile" Makefile "" "" ordersvc
  assert_eq "$(grep -m 1 'Stack' "$KIT_LF/AGENTS.md")" "$(grep -m 1 'Stack' "$t/AGENTS.md")" "AGENTS.md Stack line keeps its placeholder"
  assert_match '<your-module>' "$(cat "$t/.golangci.yml")" ".golangci.yml keeps <your-module>"
  assert_file_has_line 'APP_NAME      ?= ordersvc' "$t/Makefile" "APP_NAME falls back to the target directory name"
  assert_has_line "Tip: go.mod was not found; remember to replace '<your-module>' in .golangci.yml." "$OUT" "missing-go.mod hint"
  assert_has_line "  Module     : <your-module>" "$OUT" "module line of the summary"
  assert_has_line "  App Name   : ordersvc" "$OUT" "app name line of the summary"
}

# 03 新装即带 --local-only：status 干净、exclude 区块 N 条；重复执行结果不变
case_03_local_only_fresh() {
  local t="$WORK/03-local-only-fresh/target"
  local exclude_before
  new_target "$t" "$GO_MOD"

  run_installer --target "$t" --local-only
  assert_eq 0 "$RC" "installer exit code"
  assert_stats "$N" 0 0
  assert_has_line "  [UPDATE] .git/info/exclude (local-only entries; untracked by Git)" "$OUT" "exclude updated"
  assert_status_empty "$t"
  assert_eq "$(expected_files zh)" "$(exclude_entries "$t")" "exclude block entries"
  exclude_before="$(file_snapshot "$t/.git/info/exclude")"

  run_installer --target "$t" --local-only
  assert_eq 0 "$RC" "second run exit code"
  assert_stats 0 0 "$N"
  assert_line_count "$N" "[SKIP] " "$OUT" "second run [SKIP] lines"
  assert_line_count 0 "[SKIP-EXCLUDE] " "$OUT" "second run has no [SKIP-EXCLUDE]"
  assert_status_empty "$t"
  assert_eq "$exclude_before" "$(file_snapshot "$t/.git/info/exclude")" "exclude file unchanged by the second run"
}

# 04 先普通安装、再 --upgrade-skills --local-only：早先装的、未被改过的文件被回填
case_04_backfill() {
  local t="$WORK/04-backfill/target"
  new_target "$t" "$GO_MOD"

  run_installer --target "$t"
  assert_eq 0 "$RC" "first run exit code"
  assert_stats "$N" 0 0
  assert_eq "$N" "$(status_all "$t" | wc -l | tr -d ' ')" "all kit files visible before the backfill"

  run_installer --target "$t" --upgrade-skills --local-only
  assert_eq 0 "$RC" "second run exit code"
  assert_stats 0 "$SHARED_N" "$PROJECT_N"
  assert_eq "$(shared_files)" "$(action_paths UPDATE)" "[UPDATE] lines are exactly the shared files"
  assert_line_count 0 "[SKIP-EXCLUDE] " "$OUT" "no [SKIP-EXCLUDE]: nothing was modified locally"
  assert_status_empty "$t"
  assert_eq "$(expected_files zh)" "$(exclude_entries "$t")" "exclude block entries"
}

# 05 本地改过 AGENTS.md 后带 --local-only：只有 AGENTS.md 仍可见，并打印 [SKIP-EXCLUDE]
case_05_local_only_modified() {
  local t="$WORK/05-local-only-modified/target"
  new_target "$t" "$GO_MOD"
  run_installer --target "$t"
  assert_eq 0 "$RC" "first run exit code"
  echo "# local tweak" >> "$t/AGENTS.md"

  run_installer --target "$t" --local-only
  assert_eq 0 "$RC" "second run exit code"
  assert_stats 0 0 "$N"
  assert_line_count 1 "[SKIP-EXCLUDE] " "$OUT" "[SKIP-EXCLUDE] lines"
  assert_has_line "  [SKIP-EXCLUDE] AGENTS.md$SKIP_EXCLUDE_NOTE" "$OUT" "[SKIP-EXCLUDE] names AGENTS.md"
  assert_status "?? AGENTS.md" "$t"
  assert_eq "$(expected_except zh AGENTS.md)" "$(exclude_entries "$t")" "exclude block has the other files"
  assert_file_has_line "# local tweak" "$t/AGENTS.md" "local edit is preserved"
}

# 06 目标里已有用户自己的未跟踪 Makefile：不覆盖、不隐藏，登记 N-1 条
case_06_foreign_makefile() {
  local t="$WORK/06-foreign-makefile/target"
  new_target "$t" "$GO_MOD"
  printf 'all:\n\techo mine\n' > "$t/Makefile"

  run_installer --target "$t" --local-only
  assert_eq 0 "$RC" "installer exit code"
  assert_stats "$((N - 1))" 0 1
  assert_has_line "  [SKIP] Makefile (already exists; use --force or --upgrade-skills)" "$OUT" "foreign Makefile is skipped"
  assert_line_count 1 "[SKIP-EXCLUDE] " "$OUT" "[SKIP-EXCLUDE] lines"
  assert_has_line "  [SKIP-EXCLUDE] Makefile$SKIP_EXCLUDE_NOTE" "$OUT" "[SKIP-EXCLUDE] names Makefile"
  assert_eq $'all:\n\techo mine' "$(cat "$t/Makefile")" "user's own Makefile is left untouched"
  assert_status "?? Makefile" "$t"
  assert_eq "$(expected_target_files zh)" "$(target_files "$t")" "files in target"
  assert_eq "$(expected_except zh Makefile)" "$(exclude_entries "$t")" "exclude block has the other files"
}

# 07 套件文件全部已被 Git 跟踪：不写条目，exclude 文件原样不动
case_07_all_tracked() {
  local t="$WORK/07-all-tracked/target"
  local before
  new_target "$t" "$GO_MOD"
  run_installer --target "$t"
  assert_eq 0 "$RC" "first run exit code"
  commit_all "$t" "track the kit"
  before="$(file_snapshot "$t/.git/info/exclude")"

  run_installer --target "$t" --local-only
  assert_eq 0 "$RC" "second run exit code"
  assert_stats 0 0 "$N"
  assert_no_match '\[(UPDATE|DRY-RUN UPDATE)\] \.git/info/exclude' "$OUT" "exclude file is not written"
  assert_eq "$before" "$(file_snapshot "$t/.git/info/exclude")" "exclude file untouched by --local-only"
  assert_status_empty "$t"

  run_installer --target "$t" --upgrade-skills --local-only
  assert_eq 0 "$RC" "third run exit code"
  assert_stats 0 "$SHARED_N" "$PROJECT_N"
  assert_no_match '\[(UPDATE|DRY-RUN UPDATE)\] \.git/info/exclude' "$OUT" "exclude file is not written"
  assert_eq "$before" "$(file_snapshot "$t/.git/info/exclude")" "exclude file untouched by --upgrade-skills --local-only"
  assert_status_empty "$t"
}

# 08 只有 AGENTS.md 被 Git 跟踪：登记 N-1 条
case_08_agents_tracked() {
  local t="$WORK/08-agents-tracked/target"
  new_target "$t" "$GO_MOD"
  run_installer --target "$t"
  assert_eq 0 "$RC" "first run exit code"
  gitx -C "$t" add AGENTS.md
  gitx -C "$t" commit -q -m "track AGENTS.md"

  run_installer --target "$t" --local-only
  assert_eq 0 "$RC" "second run exit code"
  assert_stats 0 0 "$N"
  assert_line_count 0 "[SKIP-EXCLUDE] " "$OUT" "a tracked, unmodified file is not reported as modified"
  assert_has_line "  [UPDATE] .git/info/exclude (local-only entries; untracked by Git)" "$OUT" "exclude updated"
  assert_eq "$(expected_except zh AGENTS.md)" "$(exclude_entries "$t")" "exclude block has the untracked files"
  assert_status_empty "$t"

  run_installer --target "$t" --upgrade-skills --local-only
  assert_eq 0 "$RC" "third run exit code"
  assert_stats 0 "$SHARED_N" "$PROJECT_N"
  assert_eq "$(expected_except zh AGENTS.md)" "$(exclude_entries "$t")" "exclude block still has the untracked files"
  assert_status_empty "$t"
}

# 09 --dry-run --local-only：报告 N 条，但一个文件都不落盘
case_09_dry_run_local_only() {
  local t="$WORK/09-dry-run/target"
  local before
  new_target "$t" "$GO_MOD"
  before="$(file_snapshot "$t/.git/info/exclude")"

  run_installer --target "$t" --dry-run --local-only
  assert_eq 0 "$RC" "installer exit code"
  # 计数行报的是“将要做什么”，所以是 N/0/0（两个安装器在此一致）
  assert_stats "$N" 0 0
  assert_line_count "$N" "[DRY-RUN ADD] " "$OUT" "[DRY-RUN ADD] lines"
  assert_has_line "  [DRY-RUN UPDATE] .git/info/exclude ($N local-only entries)" "$OUT" "exclude update is only reported"
  assert_eq "go.mod" "$(target_files "$t")" "nothing is installed"
  assert_eq "$before" "$(file_snapshot "$t/.git/info/exclude")" "exclude file untouched"
  assert_status_empty "$t"
}

# 10 本地改过 AGENTS.md 后 --force --local-only：覆盖回套件内容，status 干净
case_10_force_local_only() {
  local t="$WORK/10-force-local-only/target"
  new_target "$t" "$GO_MOD"
  run_installer --target "$t"
  assert_eq 0 "$RC" "first run exit code"
  echo "# local tweak" >> "$t/AGENTS.md"

  run_installer --target "$t" --force --local-only
  assert_eq 0 "$RC" "second run exit code"
  assert_stats 0 "$N" 0
  assert_line_count 0 "[SKIP-EXCLUDE] " "$OUT" "no [SKIP-EXCLUDE]: --force overwrites"
  assert_no_match "# local tweak" "$(cat "$t/AGENTS.md")" "local edit is overwritten"
  assert_rendered "$t/AGENTS.md" AGENTS.md "$MODULE" "$GO_VERSION" svc
  assert_status_empty "$t"
  assert_eq "$(expected_files zh)" "$(exclude_entries "$t")" "exclude block entries"
}

# 11 -l en / --lang en：宪法与 Skills 取英文源，项目文件照常替换
case_11_lang_en() {
  local t="$WORK/11-lang-en/target"
  local rel
  new_target "$t" "$GO_MOD"

  run_installer --target "$t" -l en
  assert_eq 0 "$RC" "installer exit code (-l en)"
  assert_stats "$N" 0 0
  assert_has_line "  Language   : en" "$OUT" "language line of the summary"
  assert_eq "$(expected_target_files en)" "$(target_files "$t")" "files in target"
  assert_substituted "$t" "-l en"
  assert_file_eq "$KIT_LF/.specify/memory/constitution.md" "$t/.specify/memory/constitution.md" "constitution.md is the en source"
  while IFS= read -r rel; do
    assert_file_eq "$KIT_LF/.agents/skills/$rel" "$t/.agents/skills/$rel" ".agents/skills/$rel is the en source"
  done < <(skill_files "$KIT_LF/.agents/skills")

  # 长选项 --lang 与短选项 -l 解析一致
  run_installer --target "$t" --lang en --dry-run
  assert_eq 0 "$RC" "installer exit code (--lang en --dry-run)"
  assert_has_line "  Language   : en" "$OUT" "language line of the summary"
}

# 12 非 git 目录带 --local-only：只告警、不报错，文件照常安装
case_12_non_git_local_only() {
  local t="$WORK/12-non-git/target"
  mkdir -p "$t"
  printf '%s\n' "$GO_MOD" > "$t/go.mod"

  run_installer --target "$t" --local-only
  assert_eq 0 "$RC" "installer exit code"
  assert_stats "$N" 0 0
  assert_line_match '^  \[WARN\] --local-only skipped: .* is not a git repository\.$' "$OUT" "warning that --local-only was skipped"
  assert_eq "$(expected_target_files zh)" "$(target_files "$t")" "files in target"
  assert_substituted "$t" "non-git target"
}

# 13 不带 --local-only 的计数不受影响：新装 N/0/0，安全重跑 0/0/N，--upgrade-skills 0/共享数/项目数
case_13_counts() {
  local t="$WORK/13-counts/target"
  local rel
  new_target "$t" "$GO_MOD"

  run_installer --target "$t"
  assert_eq 0 "$RC" "first run exit code"
  assert_stats "$N" 0 0

  run_installer --target "$t"
  assert_eq 0 "$RC" "second run exit code"
  assert_stats 0 0 "$N"
  assert_line_count "$N" "[SKIP] " "$OUT" "second run [SKIP] lines"
  assert_line_count 0 "[SKIP-EXCLUDE] " "$OUT" "no [SKIP-EXCLUDE] without --local-only"
  assert_no_match '\[(UPDATE|DRY-RUN UPDATE)\] \.git/info/exclude' "$OUT" "exclude file is not touched"

  for rel in "${PROJECT_FILES[@]}"; do
    mkdir -p "$WORK/13-counts/before/$(dirname "$rel")"
    cp "$t/$rel" "$WORK/13-counts/before/$rel"
  done
  printf '# mine\n' > "$t/docs/sdd/mine.md"

  run_installer --target "$t" --upgrade-skills
  assert_eq 0 "$RC" "third run exit code"
  assert_stats 0 "$SHARED_N" "$PROJECT_N"
  assert_eq "$(shared_files)" "$(action_paths UPDATE)" "[UPDATE] lines are exactly the shared files"
  assert_line_count "$PROJECT_N" "[SKIP] " "$OUT" "third run [SKIP] lines"
  assert_line_count "$PROJECT_N" "(preserved in --upgrade-skills mode)" "$OUT" "project files are reported as preserved"
  for rel in "${PROJECT_FILES[@]}"; do
    assert_file_eq "$WORK/13-counts/before/$rel" "$t/$rel" "$rel preserved by --upgrade-skills"
  done
  assert_file_has_line "# mine" "$t/docs/sdd/mine.md" "user SDD doc is untouched"
}

# 14 --repo 传本地路径（不联网）：从本地套件仓库克隆后安装
case_14_repo_local_path() {
  local t="$WORK/14-repo/target"
  new_target "$t" "$GO_MOD"

  run_installer --target "$t" --repo "$KIT_LF_REPO"
  assert_eq 0 "$RC" "installer exit code"
  assert_stats "$N" 0 0
  assert_has_line "  Kit Source : $KIT_LF_REPO" "$OUT" "kit source line of the summary"
  assert_eq "$(expected_target_files zh)" "$(target_files "$t")" "files in target"
  assert_substituted "$t" "--repo"
  assert_copied_verbatim "$t" "$KIT_LF" "--repo"
}

# 15 管道模式（curl ... | bash）：不带 --repo 直接报错退出；带 --repo <本地路径> 正常安装
case_15_pipe_mode() {
  local t="$WORK/15-pipe/target"
  new_target "$t" "$GO_MOD"

  run_cmd "$INSTALLER" bash -s -- --target "$t"
  assert_eq 1 "$RC" "installer exit code without --repo"
  assert_has_line "Error: --repo <owner/repo> is required when running via pipe (curl | bash)." "$OUT" "error message"
  assert_eq "go.mod" "$(target_files "$t")" "nothing is installed"

  run_cmd "$INSTALLER" bash -s -- --target "$t" --repo "$KIT_LF_REPO" --local-only
  assert_eq 0 "$RC" "installer exit code with --repo"
  assert_stats "$N" 0 0
  assert_eq "$(expected_target_files zh)" "$(target_files "$t")" "files in target"
  assert_substituted "$t" "pipe mode"
  assert_status_empty "$t"
  assert_eq "$(expected_files zh)" "$(exclude_entries "$t")" "exclude block entries"
}

# 16 套件源为 CRLF（--repo 从本地套件仓库克隆出 CRLF）：仍能正确安装和替换，
#    装出来的 N 个文件与 LF 源装出来的逐字节相同（都是 LF）
case_16_crlf_repo() {
  local t="$WORK/16-crlf-repo/target"
  new_target "$t" "$GO_MOD"

  run_installer --target "$t" --repo "$KIT_CRLF_REPO"
  assert_eq 0 "$RC" "installer exit code"
  assert_stats "$N" 0 0
  assert_eq "$(expected_target_files zh)" "$(target_files "$t")" "files in target"
  assert_substituted "$t" "CRLF kit source"
  assert_copied_verbatim "$t" "$KIT_LF" "CRLF kit source"

  run_installer --target "$t" --repo "$KIT_CRLF_REPO" --upgrade-skills --local-only
  assert_eq 0 "$RC" "second run exit code"
  assert_stats 0 "$SHARED_N" "$PROJECT_N"
  assert_substituted "$t" "CRLF kit source, after --upgrade-skills"
  assert_copied_verbatim "$t" "$KIT_LF" "CRLF kit source, after --upgrade-skills"
  assert_status_empty "$t"
}

# 17 套件源的行尾变了（LF -> CRLF）之后 --upgrade-skills --local-only：早先装的文件照样回填，
#    从 CRLF 源更新的共享文件也与 LF 源逐字节相同
case_17_crlf_backfill() {
  local t="$WORK/17-crlf-backfill/target"
  new_target "$t" "$GO_MOD"
  run_installer --target "$t"
  assert_eq 0 "$RC" "first run exit code"

  run_installer --target "$t" --repo "$KIT_CRLF_REPO" --upgrade-skills --local-only
  assert_eq 0 "$RC" "second run exit code"
  assert_stats 0 "$SHARED_N" "$PROJECT_N"
  assert_line_count 0 "[SKIP-EXCLUDE] " "$OUT" "a line-ending change alone must not look like a local modification"
  assert_status_empty "$t"
  assert_eq "$(expected_files zh)" "$(exclude_entries "$t")" "exclude block entries"
  assert_substituted "$t" "after --upgrade-skills from a CRLF kit source"
  assert_copied_verbatim "$t" "$KIT_LF" "after --upgrade-skills from a CRLF kit source"
}

# 18 直接从 CRLF 检出的套件目录运行（Windows 上 core.autocrlf=true 的典型场景）。
# CRLF 的 install.sh 只有 Git Bash 能直接执行，所以这条用例只在 Git Bash 上跑。
case_18_crlf_direct() {
  local t="$WORK/18-crlf-direct/target"
  new_target "$t" "$GO_MOD"

  run_cmd "" bash "$KIT_CRLF/install.sh" --target "$t"
  assert_eq 0 "$RC" "installer exit code"
  assert_stats "$N" 0 0
  assert_has_line "  Kit Source : $KIT_CRLF" "$OUT" "kit source line of the summary"
  assert_eq "$(expected_target_files zh)" "$(target_files "$t")" "files in target"
  assert_substituted "$t" "CRLF kit directory"
  assert_copied_verbatim "$t" "$KIT_LF" "CRLF kit directory"
}

# 20 .git/info/exclude 里原有用户自己的条目：--local-only 只在后面追加托管区块，原有内容逐行保留，
#    用户的条目照样生效；重跑不改文件
case_20_exclude_user_entries() {
  local t="$WORK/20-exclude-user-entries/target"
  local line
  local before
  local after
  new_target "$t" "$GO_MOD"
  printf '*.local\n' >> "$t/.git/info/exclude"
  printf 'x\n' > "$t/debug.local"
  before="$(file_snapshot "$t/.git/info/exclude")"

  run_installer --target "$t" --local-only
  assert_eq 0 "$RC" "installer exit code"
  assert_stats "$N" 0 0
  assert_status_empty "$t"
  assert_eq "$(expected_files zh)" "$(exclude_entries "$t")" "managed block has exactly the kit files"
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    assert_file_has_line "$line" "$t/.git/info/exclude" "pre-existing exclude line is kept"
  done <<< "$before"
  # debug.local 不在托管区块里，是用户自己那条规则把它藏起来的
  assert_match '^\.git/info/exclude:[0-9]+:\*\.local' "$(gitx -C "$t" check-ignore -v debug.local)" \
    "the user's own entry is what hides debug.local"
  after="$(file_snapshot "$t/.git/info/exclude")"

  run_installer --target "$t" --local-only
  assert_eq 0 "$RC" "second run exit code"
  assert_stats 0 0 "$N"
  assert_eq "$after" "$(file_snapshot "$t/.git/info/exclude")" "exclude file unchanged by the second run"
}

# ---------- 入口 ----------
# 自检：--repo 场景克隆出来的行尾与套件仓库一致
gitx clone -q "$KIT_CRLF_REPO" "$WORK/clone-check-crlf"
gitx clone -q "$KIT_LF_REPO" "$WORK/clone-check-lf"
[[ "$(count_bytes '\r' "$WORK/clone-check-crlf/Makefile")" -eq "$(count_bytes '\n' "$WORK/clone-check-crlf/Makefile")" ]] \
  || fixture_error "cloning the CRLF kit repository did not produce CRLF files"
[[ "$(count_bytes '\r' "$WORK/clone-check-lf/Makefile")" -eq 0 ]] \
  || fixture_error "cloning the LF kit repository did not produce LF files"

HOST="$(uname -s)"
echo "install.sh regression: $INSTALLER"
echo "host: $HOST, bash $BASH_VERSION, $(git --version)"
echo "kit files: $N (shared $SHARED_N, project $PROJECT_N); work dir: $WORK"
echo ""

run_case "01 fresh install with go.mod" case_01_fresh_with_gomod
run_case "02 fresh install without go.mod" case_02_fresh_without_gomod
run_case "03 --local-only on a fresh install (idempotent)" case_03_local_only_fresh
run_case "04 backfill via --upgrade-skills --local-only" case_04_backfill
run_case "05 --local-only with a locally modified AGENTS.md" case_05_local_only_modified
run_case "06 --local-only with the user's own untracked Makefile" case_06_foreign_makefile
run_case "07 --local-only when every kit file is tracked" case_07_all_tracked
run_case "08 --local-only when only AGENTS.md is tracked" case_08_agents_tracked
run_case "09 --dry-run --local-only" case_09_dry_run_local_only
run_case "10 --force --local-only after a local edit" case_10_force_local_only
run_case "11 -l en / --lang en" case_11_lang_en
run_case "12 --local-only in a non-git directory" case_12_non_git_local_only
run_case "13 counts without --local-only" case_13_counts
run_case "14 --repo with a local kit repository" case_14_repo_local_path
run_case "15 pipe mode (curl | bash)" case_15_pipe_mode
run_case "16 CRLF kit source via --repo" case_16_crlf_repo
run_case "17 backfill after the kit source turned CRLF" case_17_crlf_backfill
case "$HOST" in
  MINGW*|MSYS*|CYGWIN*) run_case "18 CRLF kit directory run directly (Git Bash)" case_18_crlf_direct ;;
  *) echo "--- 18 CRLF kit directory run directly: skipped (a CRLF install.sh only runs under Git Bash)" ;;
esac
run_case "20 --local-only keeps the user's own entries in .git/info/exclude" case_20_exclude_user_entries

echo ""
echo "passed: $PASS, failed: $FAIL"
if [[ "$FAIL" -ne 0 ]]; then
  echo "$FAILED"
  exit 1
fi

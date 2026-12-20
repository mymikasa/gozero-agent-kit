#!/usr/bin/env bash
set -euo pipefail

# Install or upgrade gozero-agent-kit into a Go-Zero API repository (local or via Git).

SCRIPT_PATH="${BASH_SOURCE[0]:-}"
SCRIPT_ROOT=""
if [[ -n "$SCRIPT_PATH" && -f "$SCRIPT_PATH" ]]; then
  SCRIPT_ROOT="$(cd "$(dirname "$SCRIPT_PATH")" && pwd)"
fi
KIT_ROOT="$SCRIPT_ROOT"
TEMP_CLONE=""

TARGET=""
LANG_OPT="zh"
REPO=""
REF=""
MODULE=""
GO_VERSION=""
APP_NAME=""
FORCE=0
UPGRADE_SKILLS=0
LOCAL_ONLY=0
DRY_RUN=0

cleanup() {
  if [[ -n "$TEMP_CLONE" && -d "$TEMP_CLONE" ]]; then
    rm -rf "$TEMP_CLONE"
  fi
}
trap cleanup EXIT

usage() {
  cat <<'EOF'
Usage: ./install.sh --target <project-dir> [options]

Options:
  -t, --target <dir>         Target Go-Zero repository root (required)
  -l, --lang <zh|en>         Language for constitution & skills (default: zh)
  -r, --repo <git-url>       Clone kit from a remote Git URL (HTTPS or SSH)
  -b, --ref <branch|tag>     Git branch or tag to checkout when using --repo
  -m, --module <mod>         Override Go module path (auto-detected from go.mod)
  -g, --go-version <ver>     Override Go version (auto-detected from go.mod)
  -a, --app-name <name>      Override APP_NAME in Makefile
      --upgrade-skills       Overwrite ONLY constitution.md & .agents/skills/* (preserve project configs)
      --local-only           Add kit-managed files to .git/info/exclude (installed now, or earlier and still unmodified; never touches .gitignore)
  -f, --force                Overwrite all managed kit files (never deletes user SDD files)
  -n, --dry-run              Preview changes without modifying files
  -h, --help                 Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -t|--target)         TARGET="$2"; shift 2 ;;
    -l|--lang)           LANG_OPT="$2"; shift 2 ;;
    -r|--repo)           REPO="$2"; shift 2 ;;
    -b|--ref)            REF="$2"; shift 2 ;;
    -m|--module)         MODULE="$2"; shift 2 ;;
    -g|--go-version)     GO_VERSION="$2"; shift 2 ;;
    -a|--app-name)       APP_NAME="$2"; shift 2 ;;
    --upgrade-skills)    UPGRADE_SKILLS=1; shift ;;
    --local-only)        LOCAL_ONLY=1; shift ;;
    -f|--force)          FORCE=1; shift ;;
    -n|--dry-run)        DRY_RUN=1; shift ;;
    -h|--help)           usage; exit 0 ;;
    *)
      if [[ -z "$TARGET" ]]; then
        TARGET="$1"; shift
      else
        echo "Unknown argument: $1" >&2; usage; exit 1
      fi
      ;;
  esac
done

if [[ -z "$TARGET" ]]; then
  echo "Error: --target is required." >&2
  usage
  exit 1
fi

if [[ "$LANG_OPT" != "zh" && "$LANG_OPT" != "en" ]]; then
  echo "Error: --lang must be 'zh' or 'en'." >&2
  exit 1
fi

# Optional Git remote source: supports full URLs or GitHub "owner/repo" shorthand
if [[ -n "$REPO" ]]; then
  command -v git >/dev/null 2>&1 || { echo "Error: git is required when using --repo." >&2; exit 1; }
  if [[ ! -d "$REPO" && "$REPO" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
    REPO="https://github.com/$REPO.git"
  fi
  TEMP_CLONE="$(mktemp -d)"
  git_args=(clone --depth 1)
  [[ -n "$REF" ]] && git_args+=(--branch "$REF")
  git_args+=("$REPO" "$TEMP_CLONE")
  echo "Cloning kit from Git: $REPO ${REF:+(ref: $REF)} ..."
  git "${git_args[@]}"
  KIT_ROOT="$TEMP_CLONE"
elif [[ -z "$KIT_ROOT" ]]; then
  echo "Error: --repo <owner/repo> is required when running via pipe (curl | bash)." >&2
  exit 1
fi

if [[ ! -d "$TARGET" ]]; then
  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[DRY-RUN] Would create target directory: $TARGET"
  else
    mkdir -p "$TARGET"
  fi
fi

TARGET_ROOT="$TARGET"
if [[ -d "$TARGET" ]]; then
  TARGET_ROOT="$(cd "$TARGET" && pwd)"
fi

# Auto-detect module path and Go version from target go.mod
if [[ -f "$TARGET_ROOT/go.mod" ]]; then
  if [[ -z "$MODULE" ]]; then
    MODULE="$(awk '/^[[:space:]]*module[[:space:]]+/ {print $2; exit}' "$TARGET_ROOT/go.mod" | tr -d '\r')"
  fi
  if [[ -z "$GO_VERSION" ]]; then
    GO_VERSION="$(awk '/^[[:space:]]*go[[:space:]]+/ {print $2; exit}' "$TARGET_ROOT/go.mod" | tr -d '\r')"
  fi
fi

if [[ -z "$APP_NAME" ]]; then
  if [[ -n "$MODULE" ]]; then
    APP_NAME="${MODULE##*/}"
  else
    APP_NAME="$(basename "$TARGET_ROOT")"
  fi
fi

ADDED=0
UPDATED=0
SKIPPED=0
EXCLUDE_ENTRIES=()

echo "=== gozero-agent-kit Installer ==="
if [[ -n "$REPO" ]]; then
  echo "  Kit Source : $REPO${REF:+@$REF}"
else
  echo "  Kit Source : $KIT_ROOT"
fi
echo "  Target     : $TARGET_ROOT"
echo "  Language   : $LANG_OPT"
echo "  Module     : ${MODULE:-<your-module>}"
echo "  Go Version : ${GO_VERSION:-<按 go.mod 填写精确版本>}"
echo "  App Name   : $APP_NAME"
if [[ "$UPGRADE_SKILLS" -eq 1 ]]; then
  echo "  Mode       : upgrade-skills (only constitution & skills overwritten)"
elif [[ "$FORCE" -eq 1 ]]; then
  echo "  Mode       : force (overwrite all managed kit files)"
else
  echo "  Mode       : safe (skip existing files)"
fi
[[ "$DRY_RUN" -eq 1 ]] && echo "  DryRun     : ON (no files will be modified)"
[[ "$LOCAL_ONLY" -eq 1 ]] && echo "  Git Ignore : local-only (registers kit-managed untracked files in .git/info/exclude)"
echo ""

escape_sed_repl() {
  printf '%s' "$1" | sed -e 's/[\/&|]/\\&/g'
}

CR=$'\r'
# Every kit file is written with LF line endings: a kit checkout with CRLF
# line endings (Windows core.autocrlf=true) must not leak into the target, and the $-anchored Makefile
# replace below never matches a line that ends in CR. Only a CR right before a newline is removed
# (CRLF -> LF). The CR is embedded literally because BSD sed has no \r.
strip_cr_rule="s/$CR\$//"

# Write kit file $1 into $3, applying the target-specific substitutions of $2 (golangci / agents /
# makefile / none). Every file goes through sed, so the CR strip also covers verbatim copies
render_file() {
  local src_full="$1"
  local transform_kind="$2"
  local out_full="$3"
  local repl
  # Declare first and assign separately: Git Bash's bash drops the CR from an array element
  # that is initialised inside `local` (verified on bash 5.3.15), which would void the strip rule
  local sed_args
  sed_args=(-e "$strip_cr_rule")
  case "$transform_kind" in
    golangci)
      if [[ -n "$MODULE" ]]; then
        repl="$(escape_sed_repl "$MODULE")"
        sed_args+=(-e "s|<your-module>|$repl|g")
      fi
      ;;
    agents)
      if [[ -n "$GO_VERSION" ]]; then
        repl="$(escape_sed_repl "$GO_VERSION")"
        sed_args+=(-e "s|<按 go.mod 填写精确版本>|$repl|g")
      fi
      ;;
    makefile)
      if [[ -n "$APP_NAME" ]]; then
        repl="$(escape_sed_repl "$APP_NAME")"
        sed_args+=(-e "s|^APP_NAME[[:space:]]*?= app$|APP_NAME      ?= $repl|")
      fi
      ;;
  esac
  sed "${sed_args[@]}" "$src_full" > "$out_full"
}

# Whether an existing target file still equals what the kit would write now (line endings ignored)
kit_unchanged() {
  local rendered
  rendered="$(mktemp)"
  render_file "$1" "$2" "$rendered"
  local same=0
  cmp -s <(tr -d '\r' < "$3") <(tr -d '\r' < "$rendered") && same=1
  rm -f "$rendered"
  [[ "$same" -eq 1 ]]
}

install_file() {
  local src_rel="$1"
  local dst_rel="$2"
  local is_shared="$3"
  local transform_kind="${4:-none}"

  local src_full="$KIT_ROOT/$src_rel"
  local dst_full="$TARGET_ROOT/$dst_rel"
  local exists=0
  [[ -f "$dst_full" ]] && exists=1

  # --local-only backfill: an existing file that still matches the kit verbatim belongs to the kit even
  # when an earlier run installed it, so register it as well. Modified or foreign files are left alone
  # so the user's own untracked work never disappears from git status.
  local kit_owned=0
  if [[ "$LOCAL_ONLY" -eq 1 && "$exists" -eq 1 ]] && kit_unchanged "$src_full" "$transform_kind" "$dst_full"; then
    kit_owned=1
    EXCLUDE_ENTRIES+=("$dst_rel")
  fi

  local skip_reason=""
  if [[ "$UPGRADE_SKILLS" -eq 1 && "$is_shared" -ne 1 ]]; then
    skip_reason="preserved in --upgrade-skills mode"
  elif [[ "$exists" -eq 1 && "$FORCE" -ne 1 && "$UPGRADE_SKILLS" -ne 1 ]]; then
    skip_reason="already exists; use --force or --upgrade-skills"
  fi
  if [[ -n "$skip_reason" ]]; then
    echo "  [SKIP] $dst_rel ($skip_reason)"
    SKIPPED=$((SKIPPED + 1))
    if [[ "$LOCAL_ONLY" -eq 1 && "$exists" -eq 1 && "$kit_owned" -ne 1 ]]; then
      echo "  [SKIP-EXCLUDE] $dst_rel (modified locally or not from the kit; left visible to git)"
    fi
    return
  fi

  local action="ADD"
  [[ "$exists" -eq 1 ]] && action="UPDATE"

  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "  [DRY-RUN $action] $dst_rel"
  else
    mkdir -p "$(dirname "$dst_full")"
    render_file "$src_full" "$transform_kind" "$dst_full"
    echo "  [$action] $dst_rel"
  fi

  if [[ "$exists" -eq 1 ]]; then
    UPDATED=$((UPDATED + 1))
  else
    ADDED=$((ADDED + 1))
  fi
  # Written by the kit in this run (added or overwritten): always eligible for --local-only
  EXCLUDE_ENTRIES+=("$dst_rel")
}

# 1. Constitution
if [[ "$LANG_OPT" == "zh" ]]; then
  install_file ".specify/memory/constitution.zh.md" ".specify/memory/constitution.md" 1
else
  install_file ".specify/memory/constitution.md" ".specify/memory/constitution.md" 1
fi

# 2. Skills
SKILLS_SRC_REL=".agents/skills"
[[ "$LANG_OPT" == "zh" ]] && SKILLS_SRC_REL="skills-zh"

while IFS= read -r -d '' file; do
  rel="${file#"$KIT_ROOT/$SKILLS_SRC_REL/"}"
  install_file "$SKILLS_SRC_REL/$rel" ".agents/skills/$rel" 1
done < <(find "$KIT_ROOT/$SKILLS_SRC_REL" -type f -print0 | sort -z)

# 3. SDD template
install_file "docs/sdd/_template.md" "docs/sdd/_template.md" 0

# 4. Project-tailored files
install_file "AGENTS.md" "AGENTS.md" 0 agents
install_file ".golangci.yml" ".golangci.yml" 0 golangci
install_file "Makefile" "Makefile" 0 makefile

# Optional: hide newly installed files locally via .git/info/exclude (never touches .gitignore)
if [[ "$LOCAL_ONLY" -eq 1 ]]; then
  if [[ -e "$TARGET_ROOT/.git" ]]; then
    exclude_path="$(git -C "$TARGET_ROOT" rev-parse --git-path info/exclude 2>/dev/null || echo "$TARGET_ROOT/.git/info/exclude")"
    [[ "$exclude_path" != /* ]] && exclude_path="$TARGET_ROOT/$exclude_path"
    start_marker="# >>> gozero-agent-kit (local-only)"
    end_marker="# <<< gozero-agent-kit"

    # Tracked files are not affected by exclude and need no hiding
    local_only_entries=()
    if [[ "${#EXCLUDE_ENTRIES[@]}" -gt 0 ]]; then
      for entry in "${EXCLUDE_ENTRIES[@]}"; do
        if git -C "$TARGET_ROOT" ls-files --error-unmatch -- "$entry" >/dev/null 2>&1; then
          continue
        fi
        local_only_entries+=("$entry")
      done
    fi

    if [[ "${#local_only_entries[@]}" -gt 0 ]]; then
      if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "  [DRY-RUN UPDATE] .git/info/exclude (${#local_only_entries[@]} local-only entries)"
      else
        mkdir -p "$(dirname "$exclude_path")"
        touch "$exclude_path"
        tmp_existing="$(mktemp)"
        tmp_entries="$(mktemp)"
        # Extract any previous entries inside our managed block
        awk -v s="$start_marker" -v e="$end_marker" '
          $0 == s { in_block = 1; next }
          $0 == e { in_block = 0; next }
          in_block && NF { print }
        ' "$exclude_path" > "$tmp_entries"
        for entry in "${local_only_entries[@]}"; do
          printf '%s\n' "$entry" >> "$tmp_entries"
        done
        # Remove old managed block from exclude file
        awk -v s="$start_marker" -v e="$end_marker" '
          $0 == s { in_block = 1; next }
          $0 == e { in_block = 0; next }
          !in_block { print }
        ' "$exclude_path" > "$tmp_existing"
        # Command substitution drops the trailing newlines, so a rerun does not add another
        # blank line in front of the managed block
        existing_content="$(cat "$tmp_existing")"
        {
          if [[ -n "$existing_content" ]]; then
            printf '%s\n\n' "$existing_content"
          fi
          printf '%s\n' "$start_marker"
          LC_ALL=C sort -u "$tmp_entries"
          printf '%s\n' "$end_marker"
        } > "$exclude_path"
        rm -f "$tmp_existing" "$tmp_entries"
        echo "  [UPDATE] .git/info/exclude (local-only entries; untracked by Git)"
      fi
    fi
  else
    echo "  [WARN] --local-only skipped: $TARGET_ROOT is not a git repository."
  fi
fi

echo ""
echo "Done! Added: $ADDED, Updated: $UPDATED, Skipped: $SKIPPED"

if [[ -z "$MODULE" ]]; then
  echo "Tip: go.mod was not found; remember to replace '<your-module>' in .golangci.yml."
fi
if [[ "$DRY_RUN" -eq 0 ]]; then
  echo "Next steps in target repo:"
  echo "  1. Fill Golden References in AGENTS.md and check MAIN_FILE / CONFIG_FILE in Makefile."
  echo "  2. Run: make check"
fi

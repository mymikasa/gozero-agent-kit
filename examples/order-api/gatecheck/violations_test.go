//go:build gatecheck

package gatecheck_test

import (
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

// lintExpectation 描述某个夹具文件必须被某个 linter 报出的内容。
type lintExpectation struct {
	file   string // 夹具文件（相对示例模块根目录）
	linter string
	want   []string // 该 linter 在该文件中必须出现的报错文案片段
}

// lintExpectations 覆盖套件 .golangci.yml 中 depguard 以外的自定义规则；
// depguard 的期望直接取自配置里的 deny 项（见 depguardDenyEntries），不在这里重复。
var lintExpectations = []lintExpectation{
	{
		file:   "internal/service/gatecheck/context_background.go",
		linter: "forbidigo",
		want:   []string{"`context.TODO`", "`context.Background`"},
	},
	{
		file:   "internal/service/gatecheck/parallel_test.go",
		linter: "paralleltest",
		want: []string{
			"TestMissingParallel missing the call to method parallel",
			"TestSubtestMissingParallel missing the call to method parallel in test Run",
		},
	},
	{
		file:   "internal/service/gatecheck/helper_test.go",
		linter: "thelper",
		want:   []string{"t.Helper()"},
	},
	{
		file:   "internal/service/gatecheck/nolint_test.go",
		linter: "nolintlint",
		want:   []string{"should mention specific linter", "should provide explanation"},
	},
}

var (
	// depguardIssueRe 匹配 depguard 的报错文案：import '<pkg>' is not allowed from list '<rule>': <desc>
	depguardIssueRe = regexp.MustCompile(`^import '(.+)' is not allowed from list '([^']+)': (.+)$`)
	// denyPairRe 从 lint 配置中取出 deny 项的 pkg 与 desc（两者都是双引号字符串，且 desc 紧跟在 pkg 之后）。
	denyPairRe = regexp.MustCompile(`(?m)^[ \t]*-[ \t]+pkg:[ \t]+"([^"]+)"\n[ \t]+desc:[ \t]+"([^"]+)"$`)
	// descLineRe 用来核对 denyPairRe 没有漏掉任何 desc 行（例如有人改了引号风格）。
	descLineRe = regexp.MustCompile(`(?m)^[ \t]+desc:`)
)

// denyEntry 是 depguard 配置中的一个 deny 项，也是夹具必须命中的一条规则。
type denyEntry struct {
	pkg  string
	desc string
}

// findDenyEntry 按 depguard 的前缀匹配规则，找出被某条 import 命中的配置 deny 项
// （夹具导入子包，例如 internal/handler/order，同样命中配置里的 internal/handler）。
func findDenyEntry(entries []denyEntry, importPath, desc string) (denyEntry, bool) {
	for _, e := range entries {
		if e.desc == desc && (importPath == e.pkg || strings.HasPrefix(importPath, e.pkg+"/")) {
			return e, true
		}
	}
	return denyEntry{}, false
}

// depguardDenyEntries 从示例的 .golangci.yml 中取出全部 depguard deny 项。
func depguardDenyEntries(t *testing.T) []denyEntry {
	t.Helper()

	config := readFile(t, exampleRoot+"/.golangci.yml")
	matches := denyPairRe.FindAllStringSubmatch(config, -1)
	descLines := len(descLineRe.FindAllStringIndex(config, -1))
	if len(matches) != descLines {
		t.Fatalf("从 .golangci.yml 解析到 %d 个 deny 项，但共有 %d 行 desc，解析规则与配置格式不再匹配",
			len(matches), descLines)
	}

	entries := make([]denyEntry, 0, len(matches))
	for _, m := range matches {
		entries = append(entries, denyEntry{pkg: m[1], desc: m[2]})
	}
	return entries
}

// TestGateReportsViolations 用故意越界的夹具证明门禁确实会报：
// 配置里的每条规则都必须命中夹具，夹具之外的代码必须零报错，两边缺一不可。
func TestGateReportsViolations(t *testing.T) {
	t.Parallel()

	issues := runLint(t)

	for _, e := range lintExpectations {
		e := e
		t.Run(e.linter+" 报出 "+filepath.Base(e.file), func(t *testing.T) {
			t.Parallel()

			var texts []string
			for _, iss := range issues {
				if iss.FromLinter == e.linter && iss.Pos.Filename == e.file {
					texts = append(texts, iss.Text)
				}
			}
			for _, want := range e.want {
				if !containsAny(texts, want) {
					t.Errorf("%s 没有在 %s 报出包含 %q 的问题，实际报出: %q", e.linter, e.file, want, texts)
				}
			}
		})
	}

	t.Run("depguard 的每条 deny 项都必须命中夹具", func(t *testing.T) {
		t.Parallel()

		entries := depguardDenyEntries(t)

		hit := make(map[denyEntry]string, len(entries))
		for _, iss := range issues {
			if iss.FromLinter != "depguard" {
				continue
			}
			m := depguardIssueRe.FindStringSubmatch(iss.Text)
			if m == nil {
				t.Errorf("无法解析 depguard 报错文案: %q", iss.Text)
				continue
			}
			e, ok := findDenyEntry(entries, m[1], m[3])
			if !ok {
				t.Errorf("depguard 报出了配置中不存在的 deny 项（规则 %s）: %q", m[2], iss.Text)
				continue
			}
			hit[e] = iss.Pos.Filename
		}
		for _, e := range entries {
			if hit[e] == "" {
				t.Errorf("deny 项没有被任何夹具命中，请补一个越界夹具: pkg=%q desc=%q", e.pkg, e.desc)
			}
		}
	})

	t.Run("非 depguard 报错必须都有对应期望", func(t *testing.T) {
		t.Parallel()

		for _, iss := range issues {
			if iss.FromLinter == "depguard" || iss.FromLinter == "typecheck" {
				continue
			}
			if !isExpected(iss.FromLinter, iss.Pos.Filename) {
				t.Errorf("夹具触发了期望之外的 linter，请清理夹具或登记进 lintExpectations: %s:%d [%s] %s",
					iss.Pos.Filename, iss.Pos.Line, iss.FromLinter, iss.Text)
			}
		}
	})

	t.Run("夹具之外不允许任何报错", func(t *testing.T) {
		t.Parallel()

		for _, iss := range issues {
			switch {
			case iss.FromLinter == "typecheck":
				// 包一旦编译失败，它的 linter 就不会运行，夹具的报错会凭空消失。
				t.Errorf("存在编译错误，请先修复: %s:%d %s", iss.Pos.Filename, iss.Pos.Line, iss.Text)
			case !isFixtureFile(iss.Pos.Filename):
				t.Errorf("合规代码被报错: %s:%d [%s] %s", iss.Pos.Filename, iss.Pos.Line, iss.FromLinter, iss.Text)
			}
		}
	})

	t.Run("每个夹具文件都必须触发报错", func(t *testing.T) {
		t.Parallel()

		reported := make(map[string]bool, len(issues))
		for _, iss := range issues {
			reported[iss.Pos.Filename] = true
		}

		// 一个夹具文件一条也没报，说明规则失效或夹具放错了目录（不在被测规则的路径内）。
		fixtures, err := walkGoFiles(filepath.Join(exampleRoot, "internal"), isFixtureFile)
		if err != nil {
			t.Fatalf("遍历夹具目录失败: %v", err)
		}
		if len(fixtures) == 0 {
			t.Fatalf("没有找到任何夹具文件（internal/<layer>/gatecheck/*.go）")
		}
		for _, f := range fixtures {
			if !reported[f] {
				t.Errorf("夹具文件没有触发任何报错，规则可能失效或夹具放错了目录: %s", f)
			}
		}
	})
}

// containsAny 判断 texts 中是否有任一项包含 want。
func containsAny(texts []string, want string) bool {
	for _, text := range texts {
		if strings.Contains(text, want) {
			return true
		}
	}
	return false
}

// isExpected 判断某个 (linter, 文件) 组合是否登记在 lintExpectations 中。
func isExpected(linter, filename string) bool {
	for _, e := range lintExpectations {
		if e.linter == linter && e.file == filename {
			return true
		}
	}
	return false
}

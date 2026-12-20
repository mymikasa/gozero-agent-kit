//go:build gatecheck

package gatecheck_test

import (
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

// 两种安装语言应提供相同的 Go 代码，中文样板作为示例来源。
const sampleDoc = "../../../skills-zh/add-gozero-api/examples/create-order-flow.md"

// sampleFragmentFile 对应的代码块只是片段（结构体 + 装配语句），没有包声明与函数外壳，按行校验。
const sampleFragmentFile = "internal/svc/servicecontext.go"

// sampleFiles 按出现顺序把样板里的每个 go 代码块映射到示例文件；样板增删代码块时必须同步修改这张表。
var sampleFiles = []string{
	"internal/domain/unit_of_work.go",
	"internal/domain/order.go",
	"internal/model/order.go",
	"internal/dao/order_dao.go",
	"internal/dao/order_item_dao.go",
	"internal/dao/order_transaction.go",
	"internal/repo/order_repo.go",
	"internal/repo/unit_of_work.go",
	"internal/service/order_service.go",
	"internal/logic/order/create_order_logic.go",
	"internal/handler/order/create_order_handler.go",
	sampleFragmentFile,
	"internal/service/order_service_test.go",
}

// glueFiles 是示例中不由样板提供的文件（胶水代码及其测试）。
// 新增此类文件必须登记在这里，让“哪些代码不是样板”始终一目了然，也防止为了让示例编译而悄悄加文件。
var glueFiles = []string{
	"internal/config/config.go",
	"internal/types/order.go",
	"internal/handler/order/auth.go",
	"internal/handler/order/create_order_handler_test.go",
	"internal/svc/servicecontext_test.go",
	"internal/repo/unit_of_work_test.go",
	"internal/svc/unit_of_work_integration_test.go",
}

// TestExampleHasOnlySampleAndGlueFiles 保证示例 internal/ 下（夹具目录除外）只有样板文件与登记在册的胶水文件。
func TestExampleHasOnlySampleAndGlueFiles(t *testing.T) {
	t.Parallel()

	known := make(map[string]bool, len(sampleFiles)+len(glueFiles))
	for _, f := range sampleFiles {
		known[f] = true
	}
	for _, f := range glueFiles {
		known[f] = true
	}

	got, err := walkGoFiles(filepath.Join(exampleRoot, "internal"), func(rel string) bool {
		return !isFixtureFile(rel)
	})
	if err != nil {
		t.Fatalf("遍历示例目录失败: %v", err)
	}
	seen := make(map[string]bool, len(got))
	for _, f := range got {
		seen[f] = true
		if !known[f] {
			t.Errorf("示例里出现了既不是样板、也没有登记为胶水的文件: %s（请同步样板，或登记到 glueFiles）", f)
		}
	}
	for f := range known {
		if !seen[f] {
			t.Errorf("登记的文件在示例中不存在: %s", f)
		}
	}
}

// TestExampleMatchesGoldenSample 保证示例代码逐字取自套件自带的黄金样板：
// 否则 CI 验证的只是示例目录里的一份手抄本，样板本身改坏了也不会被发现。
func TestExampleMatchesGoldenSample(t *testing.T) {
	t.Parallel()

	module, ok := modulePath(readFile(t, exampleRoot+"/go.mod"))
	if !ok {
		t.Fatalf("无法从 %s/go.mod 读取 module 路径", exampleRoot)
	}
	blocks := goCodeBlocks(readFile(t, sampleDoc))
	english := goCodeBlocks(readFile(t, "../../../.agents/skills/add-gozero-api/examples/create-order-flow.md"))
	if !slices.Equal(blocks, english) {
		t.Error("中英文黄金样板的 Go 代码块不一致")
	}
	if len(blocks) != len(sampleFiles) {
		t.Fatalf("样板 %s 中有 %d 个 go 代码块，映射表 sampleFiles 只有 %d 项，请同步更新",
			sampleDoc, len(blocks), len(sampleFiles))
	}

	for i, file := range sampleFiles {
		file, block := file, strings.ReplaceAll(blocks[i], "<module>", module)
		t.Run(file, func(t *testing.T) {
			t.Parallel()
			assertSampleBlock(t, file, block)
		})
	}
}

// goCodeBlocks 按出现顺序提取 Markdown 围栏中的 go 代码块。
func goCodeBlocks(doc string) []string {
	var blocks, current []string
	inBlock := false
	for _, line := range strings.Split(doc, "\n") {
		switch {
		case !inBlock && strings.TrimSpace(line) == "```go":
			inBlock = true
			current = nil
		case inBlock && strings.TrimSpace(line) == "```":
			inBlock = false
			blocks = append(blocks, strings.Join(current, "\n")+"\n")
		case inBlock:
			current = append(current, line)
		}
	}
	return blocks
}

// assertSampleBlock 校验示例文件与对应的样板代码块逐字一致。
func assertSampleBlock(t *testing.T, file, block string) {
	t.Helper()

	got := readFile(t, exampleRoot+"/"+file)
	if file == sampleFragmentFile {
		assertFragment(t, block, got)
		return
	}
	if got != block {
		t.Errorf("示例文件与样板代码块不一致，请让两者保持逐字相同（改样板后同步示例，或反过来）：\n--- 样板代码块 ---\n%s--- 示例文件 ---\n%s", block, got)
	}
}

// assertFragment 校验片段的每个非空行都按原顺序出现在文件中（忽略缩进）。
func assertFragment(t *testing.T, fragment, file string) {
	t.Helper()

	lines := strings.Split(file, "\n")
	cursor := 0
	for _, want := range strings.Split(fragment, "\n") {
		if strings.TrimSpace(want) == "" {
			continue
		}
		for cursor < len(lines) && strings.TrimSpace(lines[cursor]) != strings.TrimSpace(want) {
			cursor++
		}
		if cursor == len(lines) {
			t.Errorf("样板片段的这一行没有按顺序出现在 %s 中: %q", sampleFragmentFile, want)
			return
		}
		cursor++
	}
}

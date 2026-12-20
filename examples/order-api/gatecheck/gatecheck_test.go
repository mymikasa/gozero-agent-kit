//go:build gatecheck

package gatecheck_test

import (
	"bytes"
	"encoding/json"
	"errors"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

const (
	// exampleRoot 是示例模块根目录；go test 的工作目录是本包目录 gatecheck/。
	exampleRoot = ".."
	// fixtureDir 是夹具目录名：只有它下面的文件被允许出现 lint 问题。
	fixtureDir = "gatecheck"
)

// lintIssue 与 lintReport 对应 golangci-lint `--output.json.path stdout` 的输出，只保留用到的字段。
type lintIssue struct {
	FromLinter string `json:"FromLinter"`
	Text       string `json:"Text"`
	Pos        struct {
		Filename string `json:"Filename"`
		Line     int    `json:"Line"`
	} `json:"Pos"`
}

type lintReport struct {
	Issues []lintIssue `json:"Issues"`
	Report struct {
		Error string `json:"Error"`
	} `json:"Report"`
}

// readFile 读取文本文件并把换行统一为 LF（Windows 上 git 可能检出 CRLF，不应影响逐字比对）。
func readFile(t *testing.T, path string) string {
	t.Helper()

	raw, err := os.ReadFile(filepath.FromSlash(path))
	if err != nil {
		t.Fatalf("读取 %s 失败: %v", path, err)
	}
	return strings.ReplaceAll(string(raw), "\r\n", "\n")
}

// modulePath 从 go.mod 文本中找出 module 路径，识别规则与安装器一致。
func modulePath(goMod string) (string, bool) {
	for _, line := range strings.Split(goMod, "\n") {
		if fields := strings.Fields(line); len(fields) >= 2 && fields[0] == "module" {
			return fields[1], true
		}
	}
	return "", false
}

// runLint 用示例自己的 .golangci.yml 对整个示例跑一次 golangci-lint。
// 在套件默认的 integration 标签之上追加 gatecheck 标签，才能把夹具与本自检代码一并纳入检查。
func runLint(t *testing.T) []lintIssue {
	t.Helper()

	bin := os.Getenv("GOLANGCI_LINT")
	if bin == "" {
		bin = "golangci-lint"
	}
	// 不设条数上限，避免默认截断吞掉夹具的报错；JSON 走 stdout，末尾会多出一段供人阅读的汇总，解码器会自动忽略。
	cmd := exec.CommandContext(t.Context(), bin, "run", //nolint:gosec // G702：二进制名取自 Makefile 变量 GOLANGCI_LINT，与 PATH 一样由运行自检的开发者控制
		"--build-tags", "integration,gatecheck",
		"--output.json.path", "stdout",
		"--max-issues-per-linter", "0",
		"--max-same-issues", "0",
		"./...")
	cmd.Dir = exampleRoot
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	out, err := cmd.Output()

	// 退出码 1 表示发现了问题，正是本自检期望的结果；其余情况一律视为自检环境故障。
	code := 0
	var exitErr *exec.ExitError
	if err != nil {
		if !errors.As(err, &exitErr) {
			t.Fatalf("无法运行 %s: %v", bin, err)
		}
		code = exitErr.ExitCode()
	}
	if code != 1 {
		t.Fatalf("golangci-lint 退出码为 %d，期望 1（0 = 夹具一条都没报，其他 = 运行出错）\nstderr:\n%s", code, stderr.String())
	}

	var report lintReport
	if err := json.NewDecoder(bytes.NewReader(out)).Decode(&report); err != nil {
		t.Fatalf("解析 golangci-lint JSON 输出失败: %v\nstderr:\n%s", err, stderr.String())
	}
	if report.Report.Error != "" {
		t.Fatalf("golangci-lint 报告了运行错误: %s", report.Report.Error)
	}

	// Windows 上输出的路径带反斜杠，统一成正斜杠后再比对。
	for i := range report.Issues {
		report.Issues[i].Pos.Filename = strings.ReplaceAll(report.Issues[i].Pos.Filename, "\\", "/")
	}
	return report.Issues
}

// isFixtureFile 判断一条报错是否落在夹具目录（internal/<layer>/gatecheck/）内。
func isFixtureFile(filename string) bool {
	return strings.HasPrefix(filename, "internal/") && strings.Contains(filename, "/"+fixtureDir+"/")
}

// walkGoFiles 收集 root 下满足 keep 的 Go 文件，返回相对示例模块根目录的正斜杠路径。
func walkGoFiles(root string, keep func(rel string) bool) ([]string, error) {
	var files []string
	err := filepath.WalkDir(root, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.IsDir() {
			return nil
		}
		rel, err := filepath.Rel(exampleRoot, path)
		if err != nil {
			return err
		}
		rel = filepath.ToSlash(rel)
		if strings.HasSuffix(rel, ".go") && keep(rel) {
			files = append(files, rel)
		}
		return nil
	})
	return files, err
}

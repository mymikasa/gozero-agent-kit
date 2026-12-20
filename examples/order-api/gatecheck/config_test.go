//go:build gatecheck

package gatecheck_test

import (
	"strings"
	"testing"
)

// kitLintConfig 是套件根目录的 lint 配置，也是安装器写进业务仓库的来源。
const kitLintConfig = "../../../.golangci.yml"

// TestLintConfigMatchesKit 保证示例的 lint 配置与安装器写进业务仓库的内容逐字一致
// （替换规则同 install.sh / install.ps1：把 <your-module> 全部替换为模块路径）。
// 配置一旦漂移，“示例通过门禁”验证的就不再是套件当前的规则。
func TestLintConfigMatchesKit(t *testing.T) {
	t.Parallel()

	module, ok := modulePath(readFile(t, exampleRoot+"/go.mod"))
	if !ok {
		t.Fatalf("无法从 %s/go.mod 读取 module 路径", exampleRoot)
	}

	want := strings.ReplaceAll(readFile(t, kitLintConfig), "<your-module>", module)
	if got := readFile(t, exampleRoot+"/.golangci.yml"); got != want {
		t.Errorf("示例的 .golangci.yml 与套件根目录配置（按安装器规则替换 <your-module>）不一致，" +
			"请在示例目录执行 make config-sync 后重新提交")
	}
}

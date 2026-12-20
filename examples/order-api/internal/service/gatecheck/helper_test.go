//go:build gatecheck

// 门禁自检夹具（故意越界）：证明套件 .golangci.yml 的 thelper 规则会报错
// （接收 *testing.T 的测试辅助函数必须首先调用 t.Helper()，否则失败位置会落在辅助函数内部）。
// 严禁模仿，严禁复制到业务代码；说明见 examples/order-api/README.md。
package gatecheck_test

import "testing"

// assertEnabled 缺少 t.Helper()。
func assertEnabled(t *testing.T, enabled bool) {
	if !enabled {
		t.Fatal("断言失败位置会落在辅助函数内部，而不是调用处")
	}
}

// TestMissingHelper 使用了缺少 t.Helper() 的辅助函数。
func TestMissingHelper(t *testing.T) {
	t.Parallel()

	assertEnabled(t, true)
}

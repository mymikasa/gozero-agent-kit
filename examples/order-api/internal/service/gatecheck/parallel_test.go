//go:build gatecheck

// 门禁自检夹具（故意越界）：证明套件 .golangci.yml 的 paralleltest 规则会报错
// （纯内存单测的顶层测试与子测试都必须调用 t.Parallel()）。
// 严禁模仿，严禁复制到业务代码；说明见 examples/order-api/README.md。
package gatecheck_test

import "testing"

// TestMissingParallel 顶层测试缺少 t.Parallel()。
func TestMissingParallel(t *testing.T) {
	t.Log("顶层测试缺少 t.Parallel()")
}

// TestSubtestMissingParallel 子测试缺少 t.Parallel()。
func TestSubtestMissingParallel(t *testing.T) {
	t.Parallel()

	for _, tc := range []string{"a", "b"} {
		t.Run(tc, func(t *testing.T) {
			t.Log(tc)
		})
	}
}

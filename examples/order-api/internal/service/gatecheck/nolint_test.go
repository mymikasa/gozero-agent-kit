//go:build gatecheck

// 门禁自检夹具（故意越界）：证明套件 .golangci.yml 的 nolintlint 规则会报错
// （//nolint 必须指明具体 linter 并给出解释：require-specific + require-explanation）。
// 严禁模仿，严禁复制到业务代码；说明见 examples/order-api/README.md。
package gatecheck_test

import "testing"

// TestBareNolint 使用了不指明 linter 的裸 //nolint。
func TestBareNolint(t *testing.T) {
	t.Parallel()

	suppressed := "nolint" //nolint
	_ = suppressed
}

// TestNolintWithoutExplanation 指明了 linter、确实压掉了一条报错，但没有给出解释。
func TestNolintWithoutExplanation(t *testing.T) { //nolint:paralleltest
	t.Log("用 //nolint 绕过 t.Parallel() 要求且不解释原因")
}

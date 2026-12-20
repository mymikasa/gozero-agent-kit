//go:build gatecheck

// 门禁自检夹具（故意越界）：证明套件 .golangci.yml 的 forbidigo 规则会报错
// （业务层内禁止新建 context.Background()/TODO()，必须透传请求 ctx）。
// 严禁模仿，严禁复制到业务代码；说明见 examples/order-api/README.md。
package gatecheck

import "context"

// NewRequestContext 在 service 层凭空新建 ctx，会丢失链路追踪与超时控制。
func NewRequestContext() (ctx context.Context, cancel context.CancelFunc) {
	ctx, cancel = context.WithCancel(context.TODO())
	_ = context.Background()
	return ctx, cancel
}

//go:build gatecheck

// 门禁自检夹具（故意越界）：证明套件 .golangci.yml 的 depguard 规则 `handler-domain` 会报错
// （handler 生产代码只能讲 types，不得 import domain；handler 的测试文件不受此限制）。
// 严禁模仿，严禁复制到业务代码；说明见 examples/order-api/README.md。
package gatecheck

import "github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/domain"

var _ domain.OrderRepo

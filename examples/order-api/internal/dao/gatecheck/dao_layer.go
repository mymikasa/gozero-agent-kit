//go:build gatecheck

// 门禁自检夹具（故意越界）：证明套件 .golangci.yml 的 depguard 规则 `dao-layer` 会报错
// （dao 只做单表 GORM 访问，不得反向依赖任何上层）。
// 严禁模仿，严禁复制到业务代码；说明见 examples/order-api/README.md。
package gatecheck

import (
	handler "github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/handler/order"
	logic "github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/logic/order"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/repo"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/service"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/types"
)

var (
	_ = repo.NewOrderRepo
	_ = service.NewOrderService
	_ = logic.NewCreateOrderLogic
	_ = handler.CreateOrderHandler
	_ = types.CreateOrderReq{}
)

//go:build gatecheck

// 门禁自检夹具（故意越界）：证明套件 .golangci.yml 的 depguard 规则 `repo-layer` 会报错
// （repo 不得直接操作 gorm，必须委托 dao）。
// 严禁模仿，严禁复制到业务代码；说明见 examples/order-api/README.md。
package gatecheck

import (
	logic "github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/logic/order"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/service"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/types"
	"gorm.io/gorm"
)

var (
	_ = types.CreateOrderReq{}
	_ = service.NewOrderService
	_ = logic.NewCreateOrderLogic
	_ gorm.DB
)

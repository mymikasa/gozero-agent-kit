//go:build gatecheck

// 门禁自检夹具（故意越界）：证明套件 .golangci.yml 的 depguard 规则 `pkg-layer` 会报错
// （internal/pkg 只能作为共享适配器，不得依赖 DTO/PO 与任何业务层）。
// 严禁模仿，严禁复制到业务代码；说明见 examples/order-api/README.md。
package gatecheck

import (
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/dao"
	handler "github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/handler/order"
	logic "github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/logic/order"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/model"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/repo"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/service"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/types"
)

var (
	_ = types.CreateOrderReq{}
	_ = model.OrderPO{}
	_ = handler.CreateOrderHandler
	_ = logic.NewCreateOrderLogic
	_ = service.NewOrderService
	_ = repo.NewOrderRepo
	_ = dao.NewOrderDAO
)

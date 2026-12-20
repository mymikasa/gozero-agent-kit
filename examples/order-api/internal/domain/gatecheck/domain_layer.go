//go:build gatecheck

// 门禁自检夹具（故意越界）：证明套件 .golangci.yml 的 depguard 规则 `domain-layer` 会报错
// （domain 内核必须保持纯 Go：不 import 任何外层包、DTO/PO、gorm 与 go-zero）。
// 其中 go-zero 以子包 `go-zero/core/logx` 的形式引入，用来验证整模块前缀拦截同样生效。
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
	"github.com/zeromicro/go-zero/core/logx"
	"gorm.io/gorm"
)

var (
	_ = handler.CreateOrderHandler
	_ = logic.NewCreateOrderLogic
	_ = service.NewOrderService
	_ = repo.NewOrderRepo
	_ = dao.NewOrderDAO
	_ = types.CreateOrderReq{}
	_ = model.OrderPO{}
	_ gorm.DB
	_ logx.Logger
)

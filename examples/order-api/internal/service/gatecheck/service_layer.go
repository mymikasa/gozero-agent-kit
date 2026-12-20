//go:build gatecheck

// 门禁自检夹具（故意越界）：证明套件 .golangci.yml 的 depguard 规则 `service-layer` 会报错。
// 严禁模仿，严禁复制到业务代码；说明见 examples/order-api/README.md。
package gatecheck

import (
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/dao"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/model"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/types"
	"gorm.io/gorm"
)

var (
	_ = types.CreateOrderReq{}
	_ = dao.NewOrderDAO
	_ = model.OrderPO{}
	_ gorm.DB
)

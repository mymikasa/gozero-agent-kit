//go:build gatecheck

// 门禁自检夹具（故意越界）：证明套件 .golangci.yml 的 depguard 规则 `handler-layer` 会报错。
// 严禁模仿，严禁复制到业务代码；说明见 examples/order-api/README.md。
package gatecheck

import (
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/dao"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/model"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/repo"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/service"
	"gorm.io/gorm"
)

var (
	_ = service.NewOrderService
	_ = repo.NewOrderRepo
	_ = dao.NewOrderDAO
	_ gorm.DB
	_ = model.OrderPO{}
)

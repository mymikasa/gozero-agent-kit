// Package svc 仅负责依赖装配（严格自底向上：DAO -> Repo -> Service），不含任何业务逻辑。
package svc

import (
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/config"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/dao"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/repo"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/service"
	"gorm.io/gorm"
)

type ServiceContext struct {
	Config       config.Config
	OrderService service.OrderService // 接口类型，方便 logic 层独立单测
}

// NewServiceContext 自底向上装配依赖。
// 样板只给出了上面的结构体与本函数内的装配语句；包声明、import 与函数外壳为可编译而补。
func NewServiceContext(c config.Config, gormDB *gorm.DB) *ServiceContext {
	transaction := dao.NewOrderTransaction(gormDB)
	uow := repo.NewUnitOfWork(transaction)
	orderService := service.NewOrderService(uow)

	return &ServiceContext{
		Config:       c,
		OrderService: orderService,
	}
}

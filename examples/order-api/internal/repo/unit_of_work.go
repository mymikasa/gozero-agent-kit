package repo

import (
	"context"

	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/dao"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/domain"
)

type unitOfWork struct {
	transaction dao.OrderTransaction
}

type txRepositories struct {
	order domain.OrderRepo
}

var _ domain.UnitOfWork = (*unitOfWork)(nil)
var _ domain.TxRepositories = (*txRepositories)(nil)

func NewUnitOfWork(transaction dao.OrderTransaction) domain.UnitOfWork {
	return &unitOfWork{transaction: transaction}
}

func (u *unitOfWork) Do(ctx context.Context, fn func(domain.TxRepositories) error) error {
	return u.transaction.Run(ctx, func(orders dao.OrderDAO, items dao.OrderItemDAO) error {
		// 每次事务独立装配仓储，避免并发请求共享事务连接。
		return fn(&txRepositories{order: NewOrderRepo(orders, items)})
	})
}

func (r *txRepositories) Order() domain.OrderRepo {
	return r.order
}

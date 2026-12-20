package service

import (
	"context"

	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/domain"
)

type OrderService interface {
	CreateOrder(ctx context.Context, order *domain.Order) (int64, error)
}

type orderService struct {
	uow domain.UnitOfWork
}

var _ OrderService = (*orderService)(nil)

func NewOrderService(uow domain.UnitOfWork) OrderService {
	return &orderService{uow: uow}
}

func (s *orderService) CreateOrder(ctx context.Context, order *domain.Order) (int64, error) {
	if len(order.Items) == 0 {
		return 0, domain.ErrOrderEmptyItems
	}
	order.Status = domain.OrderStatusPending
	order.TotalCent = order.CalculateTotal()

	var orderID int64
	err := s.uow.Do(ctx, func(repos domain.TxRepositories) error {
		id, err := repos.Order().Create(ctx, order)
		if err != nil {
			return err
		}
		orderID = id
		return nil
	})
	if err != nil {
		return 0, err
	}
	return orderID, nil
}

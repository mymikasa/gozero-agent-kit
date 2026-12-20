package repo

import (
	"context"

	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/dao"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/domain"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/model"
)

type orderRepo struct {
	orderDAO     dao.OrderDAO
	orderItemDAO dao.OrderItemDAO
}

var _ domain.OrderRepo = (*orderRepo)(nil)

func NewOrderRepo(orderDAO dao.OrderDAO, orderItemDAO dao.OrderItemDAO) domain.OrderRepo {
	return &orderRepo{
		orderDAO:     orderDAO,
		orderItemDAO: orderItemDAO,
	}
}

func (r *orderRepo) Create(ctx context.Context, order *domain.Order) (int64, error) {
	po := &model.OrderPO{
		TenantID:  order.TenantID,
		UserID:    order.UserID,
		Status:    int8(order.Status),
		TotalCent: order.TotalCent,
	}
	if err := r.orderDAO.Create(ctx, po); err != nil {
		return 0, err
	}

	itemPOs := make([]*model.OrderItemPO, 0, len(order.Items))
	for _, it := range order.Items {
		itemPOs = append(itemPOs, &model.OrderItemPO{
			OrderID:   po.ID,
			SKU:       it.SKU,
			Quantity:  it.Quantity,
			PriceCent: it.PriceCent,
		})
	}
	if err := r.orderItemDAO.BatchCreate(ctx, itemPOs); err != nil {
		return 0, err
	}
	return po.ID, nil
}

func (r *orderRepo) FindByID(ctx context.Context, tenantID, orderID int64) (*domain.Order, error) {
	po, err := r.orderDAO.FindByID(ctx, tenantID, orderID)
	if err != nil {
		return nil, err
	}
	itemPOs, err := r.orderItemDAO.ListByOrderID(ctx, po.ID)
	if err != nil {
		return nil, err
	}

	items := make([]domain.OrderItem, 0, len(itemPOs))
	for _, it := range itemPOs {
		items = append(items, domain.OrderItem{
			SKU:       it.SKU,
			Quantity:  it.Quantity,
			PriceCent: it.PriceCent,
		})
	}
	return &domain.Order{
		ID:        po.ID,
		TenantID:  po.TenantID,
		UserID:    po.UserID,
		Status:    domain.OrderStatus(po.Status),
		TotalCent: po.TotalCent,
		Items:     items,
		CreatedAt: po.CreatedAt,
	}, nil
}

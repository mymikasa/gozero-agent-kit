package dao

import (
	"context"
	"fmt"

	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/model"
	"gorm.io/gorm"
)

type OrderItemDAO interface {
	BatchCreate(ctx context.Context, items []*model.OrderItemPO) error
	ListByOrderID(ctx context.Context, orderID int64) ([]*model.OrderItemPO, error)
}

type orderItemDAO struct {
	db *gorm.DB
}

var _ OrderItemDAO = (*orderItemDAO)(nil)

func NewOrderItemDAO(db *gorm.DB) OrderItemDAO {
	return &orderItemDAO{db: db}
}

func (d *orderItemDAO) BatchCreate(ctx context.Context, items []*model.OrderItemPO) error {
	if len(items) == 0 {
		return nil
	}
	if err := d.db.WithContext(ctx).Create(&items).Error; err != nil {
		return fmt.Errorf("dao batch create order items: %w", err)
	}
	return nil
}

func (d *orderItemDAO) ListByOrderID(ctx context.Context, orderID int64) ([]*model.OrderItemPO, error) {
	var items []*model.OrderItemPO
	err := d.db.WithContext(ctx).
		Where("order_id = ?", orderID).
		Find(&items).Error
	if err != nil {
		return nil, fmt.Errorf("dao list order items order_id=%d: %w", orderID, err)
	}
	return items, nil
}

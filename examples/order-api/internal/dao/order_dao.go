package dao

import (
	"context"
	"errors"
	"fmt"

	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/domain"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/model"
	"gorm.io/gorm"
)

type OrderDAO interface {
	Create(ctx context.Context, po *model.OrderPO) error
	FindByID(ctx context.Context, tenantID, id int64) (*model.OrderPO, error)
}

type orderDAO struct {
	db *gorm.DB
}

var _ OrderDAO = (*orderDAO)(nil)

func NewOrderDAO(db *gorm.DB) OrderDAO {
	return &orderDAO{db: db}
}

func (d *orderDAO) Create(ctx context.Context, po *model.OrderPO) error {
	if err := d.db.WithContext(ctx).Create(po).Error; err != nil {
		return fmt.Errorf("dao create order: %w", err)
	}
	return nil
}

func (d *orderDAO) FindByID(ctx context.Context, tenantID, id int64) (*model.OrderPO, error) {
	var po model.OrderPO
	err := d.db.WithContext(ctx).
		Where("tenant_id = ? AND id = ?", tenantID, id).
		First(&po).Error
	if err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return nil, domain.ErrOrderNotFound
		}
		return nil, fmt.Errorf("dao find order id=%d: %w", id, err)
	}
	return &po, nil
}

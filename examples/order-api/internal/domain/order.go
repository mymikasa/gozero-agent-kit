package domain

import (
	"context"
	"errors"
	"time"
)

var (
	ErrOrderNotFound     = errors.New("order not found")
	ErrOrderEmptyItems   = errors.New("order must contain at least one item")
	ErrOrderCannotCancel = errors.New("order status does not allow cancellation")
)

type OrderStatus int8

const (
	OrderStatusPending  OrderStatus = 1
	OrderStatusPaid     OrderStatus = 2
	OrderStatusCanceled OrderStatus = 3
)

type Order struct {
	ID        int64
	TenantID  int64
	UserID    int64
	Status    OrderStatus
	TotalCent int64
	Items     []OrderItem
	CreatedAt time.Time
}

type OrderItem struct {
	SKU       string
	Quantity  int32
	PriceCent int64
}

func (o *Order) CalculateTotal() int64 {
	var sum int64
	for _, item := range o.Items {
		sum += int64(item.Quantity) * item.PriceCent
	}
	return sum
}

func (o *Order) CanCancel() bool {
	return o.Status == OrderStatusPending
}

type OrderRepo interface {
	Create(ctx context.Context, order *Order) (int64, error)
	FindByID(ctx context.Context, tenantID, orderID int64) (*Order, error)
}

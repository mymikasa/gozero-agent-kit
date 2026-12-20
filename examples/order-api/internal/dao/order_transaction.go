package dao

import (
	"context"

	"gorm.io/gorm"
)

// OrderTransaction 只负责把本次事务绑定到各单表 DAO，避免向上层暴露 GORM。
type OrderTransaction interface {
	Run(ctx context.Context, fn func(OrderDAO, OrderItemDAO) error) error
}

type orderTransaction struct {
	db *gorm.DB
}

var _ OrderTransaction = (*orderTransaction)(nil)

func NewOrderTransaction(db *gorm.DB) OrderTransaction {
	return &orderTransaction{db: db}
}

func (tr *orderTransaction) Run(ctx context.Context, fn func(OrderDAO, OrderItemDAO) error) error {
	return tr.db.WithContext(ctx).Transaction(func(txDB *gorm.DB) error {
		return fn(NewOrderDAO(txDB), NewOrderItemDAO(txDB))
	})
}

package model

import "time"

type OrderPO struct {
	ID        int64     `gorm:"column:id;primaryKey;autoIncrement"`
	TenantID  int64     `gorm:"column:tenant_id;not null;index"`
	UserID    int64     `gorm:"column:user_id;not null;index"`
	Status    int8      `gorm:"column:status;not null"`
	TotalCent int64     `gorm:"column:total_cent;not null"`
	CreatedAt time.Time `gorm:"column:created_at;autoCreateTime"`
	UpdatedAt time.Time `gorm:"column:updated_at;autoUpdateTime"`
}

func (OrderPO) TableName() string { return "orders" }

type OrderItemPO struct {
	ID        int64  `gorm:"column:id;primaryKey;autoIncrement"`
	OrderID   int64  `gorm:"column:order_id;not null;index"`
	SKU       string `gorm:"column:sku;type:varchar(64);not null"`
	Quantity  int32  `gorm:"column:quantity;not null"`
	PriceCent int64  `gorm:"column:price_cent;not null"`
}

func (OrderItemPO) TableName() string { return "order_items" }

# Golden Reference Example: Create & Get Order (5-Layer + Domain + GORM)

This reference demonstrates exact layer responsibilities, conversions, error handling, transaction propagation, and unit testing. Adapt package paths (`<module>`) and helper names to match the target repository.

---

## 1. Transaction Context Helper (`internal/pkg/tx/tx.go`)

Keeps `gorm.io/gorm` out of `service` and `repo` while propagating transactions cleanly into `dao`:

```go
package tx

import (
	"context"

	"gorm.io/gorm"
)

type txKey struct{}

type Manager interface {
	Transaction(ctx context.Context, fn func(txCtx context.Context) error) error
}

type GormManager struct {
	db *gorm.DB
}

func NewGormManager(db *gorm.DB) *GormManager {
	return &GormManager{db: db}
}

func (m *GormManager) Transaction(ctx context.Context, fn func(txCtx context.Context) error) error {
	return m.db.WithContext(ctx).Transaction(func(txDB *gorm.DB) error {
		return fn(context.WithValue(ctx, txKey{}, txDB))
	})
}

// GetDB returns the active transaction *gorm.DB if present in ctx,
// otherwise falls back to defaultDB with ctx attached.
func GetDB(ctx context.Context, defaultDB *gorm.DB) *gorm.DB {
	if txDB, ok := ctx.Value(txKey{}).(*gorm.DB); ok && txDB != nil {
		return txDB.WithContext(ctx)
	}
	return defaultDB.WithContext(ctx)
}
```

---

## 2. Domain Core (`internal/domain/order.go`)

Pure Go only — zero `gorm`, `go-zero`, `types`, or `model` imports:

```go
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
```

---

## 3. Model / PO (`internal/model/order.go`)

1:1 mapping with DB tables (`gorm` tags only):

```go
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
```

---

## 4. DAO Layer (`internal/dao/order_dao.go` & `order_item_dao.go`)

Single-table GORM operations only; maps `gorm.ErrRecordNotFound` to `domain.ErrOrderNotFound`:

```go
package dao

import (
	"context"
	"errors"
	"fmt"

	"<module>/internal/domain"
	"<module>/internal/model"
	"<module>/internal/pkg/tx"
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
	if err := tx.GetDB(ctx, d.db).Create(po).Error; err != nil {
		return fmt.Errorf("dao create order: %w", err)
	}
	return nil
}

func (d *orderDAO) FindByID(ctx context.Context, tenantID, id int64) (*model.OrderPO, error) {
	var po model.OrderPO
	err := tx.GetDB(ctx, d.db).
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
```

```go
package dao

import (
	"context"
	"fmt"

	"<module>/internal/model"
	"<module>/internal/pkg/tx"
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
	if err := tx.GetDB(ctx, d.db).Create(&items).Error; err != nil {
		return fmt.Errorf("dao batch create order items: %w", err)
	}
	return nil
}

func (d *orderItemDAO) ListByOrderID(ctx context.Context, orderID int64) ([]*model.OrderItemPO, error) {
	var items []*model.OrderItemPO
	err := tx.GetDB(ctx, d.db).
		Where("order_id = ?", orderID).
		Find(&items).Error
	if err != nil {
		return nil, fmt.Errorf("dao list order items order_id=%d: %w", orderID, err)
	}
	return items, nil
}
```

---

## 5. Repo Layer (`internal/repo/order_repo.go`)

Owns `domain <-> model` conversion, multi-table assembly, and cache (no `gorm` import):

```go
package repo

import (
	"context"

	"<module>/internal/dao"
	"<module>/internal/domain"
	"<module>/internal/model"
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
```

---

## 6. Service Layer (`internal/service/order_service.go`)

Business rules + transaction boundary (depends only on `domain` and `pkg/tx`):

```go
package service

import (
	"context"

	"<module>/internal/domain"
	"<module>/internal/pkg/tx"
)

type OrderService interface {
	CreateOrder(ctx context.Context, order *domain.Order) (int64, error)
}

type orderService struct {
	txManager tx.Manager
	orderRepo domain.OrderRepo
}

var _ OrderService = (*orderService)(nil)

func NewOrderService(txManager tx.Manager, orderRepo domain.OrderRepo) OrderService {
	return &orderService{
		txManager: txManager,
		orderRepo: orderRepo,
	}
}

func (s *orderService) CreateOrder(ctx context.Context, order *domain.Order) (int64, error) {
	if len(order.Items) == 0 {
		return 0, domain.ErrOrderEmptyItems
	}
	order.Status = domain.OrderStatusPending
	order.TotalCent = order.CalculateTotal()

	var orderID int64
	err := s.txManager.Transaction(ctx, func(txCtx context.Context) error {
		id, err := s.orderRepo.Create(txCtx, order)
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
```

---

## 7. Logic & Handler (`internal/logic/order/` & `internal/handler/order/`)

Logic converts `types <-> domain` and calls `service`:

```go
package order

import (
	"context"

	"<module>/internal/domain"
	"<module>/internal/svc"
	"<module>/internal/types"
	"github.com/zeromicro/go-zero/core/logx"
)

type CreateOrderLogic struct {
	logx.Logger
	ctx    context.Context
	svcCtx *svc.ServiceContext
}

func NewCreateOrderLogic(ctx context.Context, svcCtx *svc.ServiceContext) *CreateOrderLogic {
	return &CreateOrderLogic{
		Logger: logx.WithContext(ctx),
		ctx:    ctx,
		svcCtx: svcCtx,
	}
}

func (l *CreateOrderLogic) CreateOrder(req *types.CreateOrderReq, tenantID, userID int64) (*types.CreateOrderResp, error) {
	items := make([]domain.OrderItem, 0, len(req.Items))
	for _, it := range req.Items {
		items = append(items, domain.OrderItem{
			SKU:       it.SKU,
			Quantity:  it.Quantity,
			PriceCent: it.PriceCent,
		})
	}

	id, err := l.svcCtx.OrderService.CreateOrder(l.ctx, &domain.Order{
		TenantID: tenantID,
		UserID:   userID,
		Items:    items,
	})
	if err != nil {
		return nil, err
	}
	return &types.CreateOrderResp{OrderID: id}, nil
}
```

Handler uses `httpx` exclusively:

```go
package order

import (
	"net/http"

	logic "<module>/internal/logic/order"
	"<module>/internal/svc"
	"<module>/internal/types"
	"github.com/zeromicro/go-zero/rest/httpx"
)

func CreateOrderHandler(svcCtx *svc.ServiceContext) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		var req types.CreateOrderReq
		if err := httpx.Parse(r, &req); err != nil {
			httpx.ErrorCtx(r.Context(), w, err)
			return
		}

		// Extract tenantID & userID from auth middleware context (never trust client body)
		tenantID, userID := extractAuth(r.Context())

		l := logic.NewCreateOrderLogic(r.Context(), svcCtx)
		resp, err := l.CreateOrder(&req, tenantID, userID)
		if err != nil {
			httpx.ErrorCtx(r.Context(), w, err)
			return
		}
		httpx.OkJsonCtx(r.Context(), w, resp)
	}
}
```

---

## 8. ServiceContext Wiring (`internal/svc/servicecontext.go`)

Straight-line bottom-up wiring (`DAO -> Repo -> Service`), holding services as interfaces on `ServiceContext`:

```go
type ServiceContext struct {
	Config       config.Config
	OrderService service.OrderService // Interface type for easy logic testing
}

txManager := tx.NewGormManager(gormDB)
orderDAO := dao.NewOrderDAO(gormDB)
orderItemDAO := dao.NewOrderItemDAO(gormDB)
orderRepo := repo.NewOrderRepo(orderDAO, orderItemDAO)
orderService := service.NewOrderService(txManager, orderRepo)
```

---

## 9. Service Unit Test (`internal/service/order_service_test.go`)

Table-driven, zero external DB dependencies, `-race` safe:

```go
package service_test

import (
	"context"
	"errors"
	"testing"

	"<module>/internal/domain"
	"<module>/internal/service"
)

type noopTxManager struct{}

func (noopTxManager) Transaction(ctx context.Context, fn func(context.Context) error) error {
	return fn(ctx)
}

type stubOrderRepo struct {
	createFn func(ctx context.Context, o *domain.Order) (int64, error)
}

func (s stubOrderRepo) Create(ctx context.Context, o *domain.Order) (int64, error) {
	return s.createFn(ctx, o)
}

func (s stubOrderRepo) FindByID(context.Context, int64, int64) (*domain.Order, error) {
	return nil, domain.ErrOrderNotFound
}

func TestOrderService_CreateOrder(t *testing.T) {
	t.Parallel()

	tests := []struct {
		name    string
		order   *domain.Order
		repoErr error
		wantID  int64
		wantErr error
	}{
		{
			name:    "empty items rejected",
			order:   &domain.Order{TenantID: 1, UserID: 10},
			wantErr: domain.ErrOrderEmptyItems,
		},
		{
			name: "valid order calculates total and persists",
			order: &domain.Order{
				TenantID: 1,
				UserID:   10,
				Items:    []domain.OrderItem{{SKU: "A1", Quantity: 2, PriceCent: 500}},
			},
			wantID: 42,
		},
	}

	for _, tc := range tests {
		tc := tc
		t.Run(tc.name, func(t *testing.T) {
			t.Parallel()
			svc := service.NewOrderService(noopTxManager{}, stubOrderRepo{
				createFn: func(_ context.Context, o *domain.Order) (int64, error) {
					if o.TotalCent != 1000 {
						t.Fatalf("unexpected total: %d", o.TotalCent)
					}
					return tc.wantID, tc.repoErr
				},
			})

			gotID, err := svc.CreateOrder(context.Background(), tc.order)
			if !errors.Is(err, tc.wantErr) {
				t.Fatalf("err = %v, want %v", err, tc.wantErr)
			}
			if gotID != tc.wantID {
				t.Fatalf("id = %d, want %d", gotID, tc.wantID)
			}
		})
	}
}
```

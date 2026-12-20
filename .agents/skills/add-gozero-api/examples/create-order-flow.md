# Golden Reference Example: Create & Get Order (5-Layer + Domain + GORM)

This reference demonstrates exact layer responsibilities, conversions, error handling, transaction-scoped repositories, and unit testing. Adapt package paths (`<module>`) and helper names to match the target repository.

---

## 1. Unit of Work contract (`internal/domain/unit_of_work.go`)

The outer service chooses which operations must commit together. Only the repositories supplied to the callback participate in the transaction. Never retain them after it returns. Ordinary reads can use a regular injected repository.

```go
package domain

import "context"

// UnitOfWork 在回调成功且事务提交后才返回 nil。
type UnitOfWork interface {
	Do(ctx context.Context, fn func(TxRepositories) error) error
}

// TxRepositories 仅在当前回调内有效，禁止缓存或跨协程使用。
type TxRepositories interface {
	Order() OrderRepo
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
```

```go
package dao

import (
	"context"
	"fmt"

	"<module>/internal/model"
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
```

`internal/dao/order_transaction.go` binds both single-table DAOs to the same `txDB`. GORM handles commit and rollback.

```go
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

`internal/repo/unit_of_work.go` constructs fresh repositories per callback. Never put database handles in `ctx` or open an independent transaction inside the callback.

```go
package repo

import (
	"context"

	"<module>/internal/dao"
	"<module>/internal/domain"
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
```

---

## 6. Service Layer (`internal/service/order_service.go`)

Business rules + transaction boundary (depends only on `domain` and the standard library):

```go
package service

import (
	"context"

	"<module>/internal/domain"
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

		// 从鉴权中间件上下文提取 tenantID 与 userID（绝不信任客户端请求体）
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
	OrderService service.OrderService // 接口类型，方便 logic 层独立单测
}

transaction := dao.NewOrderTransaction(gormDB)
uow := repo.NewUnitOfWork(transaction)
orderService := service.NewOrderService(uow)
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

type stubUnitOfWork struct {
	repo      domain.OrderRepo
	beginErr  error
	commitErr error
	calls     int
	fnErr     error
}

var _ domain.UnitOfWork = (*stubUnitOfWork)(nil)
var _ domain.TxRepositories = (*stubUnitOfWork)(nil)

func (s *stubUnitOfWork) Do(_ context.Context, fn func(domain.TxRepositories) error) error {
	s.calls++
	if s.beginErr != nil {
		return s.beginErr
	}
	s.fnErr = fn(s)
	if s.fnErr != nil {
		return s.fnErr
	}
	return s.commitErr
}

func (s *stubUnitOfWork) Order() domain.OrderRepo { return s.repo }

type stubOrderRepo struct {
	createFn func(ctx context.Context, o *domain.Order) (int64, error)
}

var _ domain.OrderRepo = (*stubOrderRepo)(nil)

func (s stubOrderRepo) Create(ctx context.Context, o *domain.Order) (int64, error) {
	return s.createFn(ctx, o)
}

func (s stubOrderRepo) FindByID(context.Context, int64, int64) (*domain.Order, error) {
	return nil, domain.ErrOrderNotFound
}

func TestOrderService_CreateOrder(t *testing.T) {
	t.Parallel()

	errBegin := errors.New("begin failed")
	errWrite := errors.New("write failed")
	errCommit := errors.New("commit failed")
	tests := []struct {
		name       string
		empty      bool
		beginErr   error
		repoErr    error
		commitErr  error
		wantCalls  int
		wantWrites int
		wantID     int64
		wantErr    error
	}{
		{name: "空商品明细应拒绝创建", empty: true, wantErr: domain.ErrOrderEmptyItems},
		{name: "合法订单正确计算总价并落库", wantCalls: 1, wantWrites: 1, wantID: 42},
		{name: "开启事务失败不写入", beginErr: errBegin, wantCalls: 1, wantErr: errBegin},
		{name: "仓储错误返回给工作单元", repoErr: errWrite, wantCalls: 1, wantWrites: 1, wantErr: errWrite},
		{name: "提交失败不返回订单号", commitErr: errCommit, wantCalls: 1, wantWrites: 1, wantErr: errCommit},
	}

	for _, tc := range tests {
		tc := tc
		t.Run(tc.name, func(t *testing.T) {
			t.Parallel()
			ctx := t.Context()
			order := &domain.Order{TenantID: 1, UserID: 10}
			if !tc.empty {
				order.Items = []domain.OrderItem{{SKU: "A1", Quantity: 2, PriceCent: 500}}
			}
			writes := 0
			uow := &stubUnitOfWork{beginErr: tc.beginErr, commitErr: tc.commitErr}
			uow.repo = stubOrderRepo{createFn: func(gotCtx context.Context, o *domain.Order) (int64, error) {
				writes++
				if gotCtx != ctx || o.TenantID != 1 || o.UserID != 10 || o.TotalCent != 1000 || o.Status != domain.OrderStatusPending {
					t.Fatalf("请求上下文或落库字段异常: %+v", o)
				}
				return 42, tc.repoErr
			}}

			gotID, err := service.NewOrderService(uow).CreateOrder(ctx, order)
			if !errors.Is(err, tc.wantErr) || gotID != tc.wantID {
				t.Fatalf("CreateOrder = (%d, %v), want (%d, %v)", gotID, err, tc.wantID, tc.wantErr)
			}
			if uow.calls != tc.wantCalls || writes != tc.wantWrites || !errors.Is(uow.fnErr, tc.repoErr) {
				t.Fatalf("事务次数=%d, 写入次数=%d, 回调错误=%v", uow.calls, writes, uow.fnErr)
			}
		})
	}
}
```

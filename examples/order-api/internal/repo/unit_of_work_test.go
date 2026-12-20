package repo_test

import (
	"context"
	"errors"
	"testing"

	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/dao"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/domain"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/model"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/repo"
)

// 同一替身提供事务内的两个 DAO，记录主表生成的 ID 是否用于明细。
type stubTransaction struct {
	order *model.OrderPO
	items []*model.OrderItemPO
	err   error
}

var _ dao.OrderTransaction = (*stubTransaction)(nil)
var _ dao.OrderDAO = (*stubTransaction)(nil)
var _ dao.OrderItemDAO = (*stubTransaction)(nil)

func (s *stubTransaction) Run(_ context.Context, fn func(dao.OrderDAO, dao.OrderItemDAO) error) error {
	return fn(s, s)
}

func (s *stubTransaction) Create(_ context.Context, order *model.OrderPO) error {
	order.ID = 42
	s.order = order
	return nil
}

func (s *stubTransaction) BatchCreate(_ context.Context, items []*model.OrderItemPO) error {
	s.items = items
	return s.err
}

func (*stubTransaction) FindByID(context.Context, int64, int64) (*model.OrderPO, error) {
	panic("创建订单不应查询主表")
}

func (*stubTransaction) ListByOrderID(context.Context, int64) ([]*model.OrderItemPO, error) {
	panic("创建订单不应查询明细")
}

func TestUnitOfWork_CreateOrder(t *testing.T) {
	t.Parallel()
	for _, tc := range []struct {
		name string
		err  error
		id   int64
	}{
		{name: "两表关联同一个订单号", id: 42},
		{name: "明细错误原样传出工作单元", err: errors.New("batch failed")},
	} {
		t.Run(tc.name, func(t *testing.T) {
			t.Parallel()
			ctx := t.Context()
			tr := &stubTransaction{err: tc.err}
			order := &domain.Order{
				TenantID: 7, UserID: 9, Status: domain.OrderStatusPending, TotalCent: 800,
				Items: []domain.OrderItem{{SKU: "A", Quantity: 2, PriceCent: 300}, {SKU: "B", Quantity: 1, PriceCent: 200}},
			}
			var id int64
			err := repo.NewUnitOfWork(tr).Do(ctx, func(repos domain.TxRepositories) error {
				var err error
				id, err = repos.Order().Create(ctx, order)
				return err
			})
			if !errors.Is(err, tc.err) || id != tc.id {
				t.Fatalf("id=%d, err=%v, want %d, %v", id, err, tc.id, tc.err)
			}
			if tr.order == nil || tr.order.TenantID != 7 || tr.order.UserID != 9 || tr.order.Status != 1 || tr.order.TotalCent != 800 {
				t.Fatalf("主表字段异常: %+v", tr.order)
			}
			if len(tr.items) != len(order.Items) {
				t.Fatalf("明细数量异常: %d", len(tr.items))
			}
			for i, item := range tr.items {
				want := order.Items[i]
				if item.OrderID != 42 || item.SKU != want.SKU || item.Quantity != want.Quantity || item.PriceCent != want.PriceCent {
					t.Fatalf("明细 %d 字段异常: %+v", i, item)
				}
			}
		})
	}
}

package service_test

import (
	"context"
	"errors"
	"testing"

	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/domain"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/service"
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

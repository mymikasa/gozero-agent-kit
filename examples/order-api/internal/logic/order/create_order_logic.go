package order

import (
	"context"

	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/domain"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/svc"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/types"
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

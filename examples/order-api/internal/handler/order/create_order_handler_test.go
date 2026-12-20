package order_test

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"testing"

	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/domain"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/handler/order"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/svc"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/types"
)

// 胶水验证测试（样板未提供、为可编译而补）：覆盖 types DTO、extractAuth 与 ServiceContext 注入三处胶水。

// stubOrderService 是 service.OrderService 的接口 Stub，用来记录 handler 链路实际传入的参数。
type stubOrderService struct {
	createOrder func(ctx context.Context, o *domain.Order) (int64, error)
}

func (s stubOrderService) CreateOrder(ctx context.Context, o *domain.Order) (int64, error) {
	return s.createOrder(ctx, o)
}

func TestCreateOrderHandler(t *testing.T) {
	t.Parallel()

	tests := []struct {
		name       string
		withAuth   bool
		wantTenant int64
		wantUser   int64
	}{
		{
			name:       "从鉴权上下文提取 tenantID 与 userID 并透传",
			withAuth:   true,
			wantTenant: 1,
			wantUser:   10,
		},
		{
			name:     "缺少鉴权信息时身份为零值",
			withAuth: false,
		},
	}

	for _, tc := range tests {
		tc := tc
		t.Run(tc.name, func(t *testing.T) {
			t.Parallel()

			var got domain.Order
			svcCtx := &svc.ServiceContext{
				OrderService: stubOrderService{
					createOrder: func(_ context.Context, o *domain.Order) (int64, error) {
						got = *o
						return 42, nil
					},
				},
			}

			// 鉴权信息由中间件写入 ctx，这里用 WithAuth 模拟中间件已完成鉴权。
			ctx := t.Context()
			if tc.withAuth {
				ctx = order.WithAuth(ctx, tc.wantTenant, tc.wantUser)
			}

			body := `{"items":[{"sku":"A1","quantity":2,"priceCent":500}]}`
			req := httptest.NewRequestWithContext(ctx, http.MethodPost, "/api/order/create", strings.NewReader(body))
			req.Header.Set("Content-Type", "application/json")
			resp := httptest.NewRecorder()

			order.CreateOrderHandler(svcCtx).ServeHTTP(resp, req)

			if resp.Code != http.StatusOK {
				t.Fatalf("status = %d, want %d, body = %s", resp.Code, http.StatusOK, resp.Body.String())
			}
			var gotResp types.CreateOrderResp
			if err := json.NewDecoder(resp.Body).Decode(&gotResp); err != nil {
				t.Fatalf("解析响应失败: %v", err)
			}
			if gotResp.OrderID != 42 {
				t.Fatalf("orderId = %d, want 42", gotResp.OrderID)
			}

			// 身份必须来自鉴权上下文，明细必须由 types 转换为 domain 后原样透传。
			if got.TenantID != tc.wantTenant || got.UserID != tc.wantUser {
				t.Fatalf("身份透传错误: tenantID/userID = %d/%d, want %d/%d",
					got.TenantID, got.UserID, tc.wantTenant, tc.wantUser)
			}
			wantItems := []domain.OrderItem{{SKU: "A1", Quantity: 2, PriceCent: 500}}
			if !slices.Equal(got.Items, wantItems) {
				t.Fatalf("明细转换错误: %+v, want %+v", got.Items, wantItems)
			}
		})
	}
}

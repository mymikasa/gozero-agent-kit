package order

import (
	"net/http"

	logic "github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/logic/order"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/svc"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/types"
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

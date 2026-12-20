// Package types 存放 HTTP DTO（请求/响应模型），仅允许 handler 与 logic 两层使用。
// 样板未提供、为可编译而补。
package types

// CreateOrderReq 创建订单请求；租户与用户身份不放在请求体里，统一取自鉴权上下文。
type CreateOrderReq struct {
	Items []CreateOrderItem `json:"items"`
}

// CreateOrderItem 订单明细请求项。
type CreateOrderItem struct {
	SKU       string `json:"sku"`
	Quantity  int32  `json:"quantity"`
	PriceCent int64  `json:"priceCent"`
}

// CreateOrderResp 创建订单响应。
type CreateOrderResp struct {
	OrderID int64 `json:"orderId"`
}

package order

import "context"

// 鉴权上下文胶水：样板未提供、为可编译而补。
// 真实项目应由鉴权中间件解析令牌后写入 ctx，handler 只读不写，绝不信任请求体中的租户标识。

// authKey 是鉴权信息在 ctx 中的键类型；空结构体避免与其他 ctx 键冲突。
type authKey struct{}

// authInfo 是一次请求的调用方身份。
type authInfo struct {
	tenantID int64
	userID   int64
}

// WithAuth 由鉴权中间件调用，把解析出的 tenantID / userID 写入请求 ctx。
func WithAuth(ctx context.Context, tenantID, userID int64) context.Context {
	return context.WithValue(ctx, authKey{}, authInfo{tenantID: tenantID, userID: userID})
}

// extractAuth 从 ctx 提取 tenantID 与 userID；缺少鉴权信息时返回零值，是否拒绝请求由鉴权中间件决定。
func extractAuth(ctx context.Context) (tenantID, userID int64) {
	info, ok := ctx.Value(authKey{}).(authInfo)
	if !ok {
		return 0, 0
	}
	return info.tenantID, info.userID
}

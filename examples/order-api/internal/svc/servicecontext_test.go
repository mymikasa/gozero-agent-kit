package svc_test

import (
	"testing"

	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/config"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/svc"
)

// 胶水验证测试（样板未提供、为可编译而补）：NewServiceContext 必须自底向上完成装配。
func TestNewServiceContext(t *testing.T) {
	t.Parallel()

	// 装配阶段不会触达数据库，传 nil *gorm.DB 即可验证依赖接线。
	svcCtx := svc.NewServiceContext(config.Config{}, nil)

	if svcCtx.OrderService == nil {
		t.Fatal("OrderService 未完成装配")
	}
}

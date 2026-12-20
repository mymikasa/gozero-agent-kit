//go:build integration

package svc_test

import (
	"errors"
	"path/filepath"
	"slices"
	"testing"

	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/config"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/dao"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/domain"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/model"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/repo"
	"github.com/mymikasa/gozero-agent-kit/examples/order-api/internal/svc"
	"gorm.io/driver/sqlite"
	"gorm.io/gorm"
)

// 每个测试独占数据库文件，事务连接和普通连接可以看到同一份已提交数据。
func openOrderDB(t *testing.T) *gorm.DB {
	t.Helper()
	db, err := gorm.Open(sqlite.Open(filepath.Join(t.TempDir(), "orders.db")), &gorm.Config{})
	if err != nil {
		t.Fatal(err)
	}
	pool, err := db.DB()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if err := pool.Close(); err != nil {
			t.Error(err)
		}
	})
	if err := db.WithContext(t.Context()).AutoMigrate(&model.OrderPO{}, &model.OrderItemPO{}); err != nil {
		t.Fatal(err)
	}
	return db
}

func assertEmptyOrderTables(t *testing.T, db *gorm.DB) {
	t.Helper()
	for _, table := range []any{&model.OrderPO{}, &model.OrderItemPO{}} {
		var count int64
		if err := db.WithContext(t.Context()).Model(table).Count(&count).Error; err != nil || count != 0 {
			t.Fatalf("%T 预期回滚后无记录, count=%d, err=%v", table, count, err)
		}
	}
}

func TestOrderUnitOfWork(t *testing.T) {
	t.Parallel()
	newOrder := func() *domain.Order {
		return &domain.Order{TenantID: 7, UserID: 9, Items: []domain.OrderItem{{SKU: "A1", Quantity: 2, PriceCent: 500}}}
	}

	t.Run("提交后普通仓储可读且隔离租户", func(t *testing.T) {
		t.Parallel()
		ctx := t.Context()
		db := openOrderDB(t)
		order := newOrder()
		id, err := svc.NewServiceContext(config.Config{}, db).OrderService.CreateOrder(ctx, order)
		if err != nil || id <= 0 {
			t.Fatalf("创建订单失败: id=%d, err=%v", id, err)
		}
		reader := repo.NewOrderRepo(dao.NewOrderDAO(db), dao.NewOrderItemDAO(db))
		got, err := reader.FindByID(ctx, order.TenantID, id)
		if err != nil || got == nil || got.ID != id || got.TotalCent != 1000 || !slices.Equal(got.Items, order.Items) {
			t.Fatalf("提交后订单或明细异常: %+v, err=%v", got, err)
		}
		if _, err := reader.FindByID(ctx, order.TenantID+1, id); !errors.Is(err, domain.ErrOrderNotFound) {
			t.Fatalf("跨租户读取错误: %v", err)
		}
	})

	t.Run("明细插入失败回滚主表", func(t *testing.T) {
		t.Parallel()
		ctx := t.Context()
		db := openOrderDB(t)
		// 只在测试库拒绝明细写入，确保故障发生在主表写入之后。
		if err := db.WithContext(ctx).Exec(`CREATE TRIGGER reject_item BEFORE INSERT ON order_items
			BEGIN SELECT RAISE(ABORT, 'reject item'); END`).Error; err != nil {
			t.Fatal(err)
		}
		id, err := svc.NewServiceContext(config.Config{}, db).OrderService.CreateOrder(ctx, newOrder())
		if err == nil || id != 0 {
			t.Fatalf("预期创建失败: id=%d, err=%v", id, err)
		}
		assertEmptyOrderTables(t, db)
	})

	t.Run("事务内可读取两表且回调失败全部回滚", func(t *testing.T) {
		t.Parallel()
		ctx := t.Context()
		db := openOrderDB(t)
		uow := repo.NewUnitOfWork(dao.NewOrderTransaction(db))
		errAbort := errors.New("abort after write")
		order := newOrder()
		err := uow.Do(ctx, func(repos domain.TxRepositories) error {
			id, err := repos.Order().Create(ctx, order)
			if err != nil {
				return err
			}
			got, err := repos.Order().FindByID(ctx, order.TenantID, id)
			if err != nil || got == nil || !slices.Equal(got.Items, order.Items) {
				t.Fatalf("事务内未读到刚写入的订单和明细: %+v, err=%v", got, err)
			}
			return errAbort
		})
		if !errors.Is(err, errAbort) {
			t.Fatalf("回调错误未透传: %v", err)
		}
		assertEmptyOrderTables(t, db)
	})
}

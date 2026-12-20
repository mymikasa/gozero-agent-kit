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

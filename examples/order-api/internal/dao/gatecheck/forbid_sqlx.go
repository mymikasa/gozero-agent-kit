//go:build gatecheck

// 门禁自检夹具（故意越界）：证明套件 .golangci.yml 的 depguard 规则 `forbid-sqlx` 会报错
// （项目统一使用 GORM，禁止 go-zero sqlx）。
// 严禁模仿，严禁复制到业务代码；说明见 examples/order-api/README.md。
package gatecheck

import "github.com/zeromicro/go-zero/core/stores/sqlx"

var _ sqlx.SqlConn

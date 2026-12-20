// Package config 定义服务配置。样板未提供、为可编译而补：
// 样板中的 `Config config.Config` 指 goctl 约定下项目自带的 internal/config 包，而非 go-zero 的 rest 包。
package config

import "github.com/zeromicro/go-zero/rest"

// Config 服务配置：嵌入 go-zero rest 服务端配置，业务配置项按需追加。
type Config struct {
	rest.RestConf
}

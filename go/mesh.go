// Package mesh 是 MeshNet 手机客户端的 Go 核心门面，供 gomobile bind 使用（Swift 前缀 Mesh）。
//
// 这是 iOS 仓库里的原型：模块路径取 github.com/5ibug/meshnet/mobile，
// 因而可以导入 github.com/5ibug/meshnet/internal/...（internal 按导入路径前缀判断）。
// 接口与 docs/design.md 第 7 章一致，之后应整体搬进 Go 仓库的 mobile/ 目录。
//
// 只使用 gomobile 支持的类型；复杂数据一律传 JSON 字符串。
package mesh

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/netip"
	"runtime"
	"runtime/debug"
	"slices"
	"sync"
	"time"

	"golang.zx2c4.com/wireguard/tun"

	"github.com/5ibug/meshnet/internal/client"
	"github.com/5ibug/meshnet/internal/protocol"
)

// Host 由宿主实现（iOS：PacketTunnelProvider）。在 Go 的线程上调用，可以阻塞。
type Host interface {
	// OpenTUN 按 cfgJSON 设置系统 VPN 并返回 TUN 文件描述符（所有权交给 Go）。
	// cfgJSON: {"ip":"10.88.0.7","prefix":"10.88.0.0/16","mtu":1280,"dns":"10.88.255.254","dns_suffix":"mesh","routes":[...]}
	OpenTUN(cfgJSON string) (int32, error)
	// UpdateRoutes 在对端子网路由变化时调用（routesJSON 为网段数组），宿主重新设置 includedRoutes。
	UpdateRoutes(routesJSON string) error
	// ProtectFD 让套接字绕过 VPN（Android 用；iOS 返回 true）。
	ProtectFD(fd int32) bool
	// OnStatus 推送 client.Status 的 JSON（目前只在连接建立时推送一次）。
	OnStatus(statusJSON string)
	// Log 输出一行日志。
	Log(msg string)
}

// Config 是创建引擎的参数。
type Config struct {
	StatePath string // state.json 路径（iOS：App Group 里）
	Hostname  string
	Version   string
	MTU       int
	LowMemory bool // iOS 扩展：限制 Go 运行时与 wireguard-go 的内存
	Verbose   bool
}

// Engine 包装 client.Backend。
type Engine struct {
	cfg  Config
	host Host
	b    *client.Backend
	tun  *tunHolder

	mu      sync.Mutex
	cancel  context.CancelFunc
	done    chan struct{}
	routes  []netip.Prefix
	lastCfg tunConfig
}

type tunConfig struct {
	IP        string   `json:"ip"`
	Prefix    string   `json:"prefix"`
	MTU       int      `json:"mtu"`
	DNS       string   `json:"dns"`
	DNSSuffix string   `json:"dns_suffix"`
	Routes    []string `json:"routes"`
}

var tuneOnce sync.Once

// NewEngine 创建引擎（不启动）。
func NewEngine(cfg *Config, host Host) (e *Engine, err error) {
	defer recoverErr(&err)
	if cfg == nil || cfg.StatePath == "" {
		return nil, errors.New("缺少 StatePath")
	}
	if host == nil {
		return nil, errors.New("缺少 Host")
	}
	if cfg.LowMemory {
		tuneOnce.Do(tuneForExtension)
	}
	e = &Engine{cfg: *cfg, host: host}
	e.tun = &tunHolder{logf: e.logf}
	o := client.Options{
		StatePath: cfg.StatePath,
		Hostname:  cfg.Hostname,
		Version:   cfg.Version,
		MTU:       cfg.MTU,
		Verbose:   cfg.Verbose,
		// 指定监听端口时不做端口映射（iOS 沙盒拿不到默认网关，也不能执行 route 命令）
		ListenAddr: ":41700",
		MakeTUN:    e.makeTUN,
		OnNetMap:   e.onNetMap,
		Logf:       e.logf,
	}
	e.b = client.NewBackend(o)
	return e, nil
}

// Start 在后台运行连接循环（断线自动重连），立即返回。
func (e *Engine) Start() (err error) {
	defer recoverErr(&err)
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.cancel != nil {
		return nil
	}
	// iOS 的连接开关由系统 VPN 决定：启动时清除"已断开"标记
	st, err := client.LoadState(e.cfg.StatePath)
	if err != nil {
		return err
	}
	if st.Token == "" {
		return errors.New("尚未登录")
	}
	if st.Disconnected {
		st.Disconnected = false
		if err := st.Save(e.cfg.StatePath); err != nil {
			return err
		}
	}
	ctx, cancel := context.WithCancel(context.Background())
	e.cancel, e.done = cancel, make(chan struct{})
	go func(done chan struct{}) {
		defer close(done)
		defer func() {
			if r := recover(); r != nil {
				e.logf("引擎异常退出: %v\n%s", r, debug.Stack())
			}
		}()
		if err := e.b.Run(ctx); err != nil {
			e.logf("引擎退出: %v", err)
		}
	}(e.done)
	return nil
}

// Stop 停止连接并等待退出（最多 10 秒），关闭虚拟网卡。
func (e *Engine) Stop(userInitiated bool) {
	defer recoverLog(e)
	e.mu.Lock()
	cancel, done := e.cancel, e.done
	e.cancel, e.done = nil, nil
	e.mu.Unlock()
	if cancel == nil {
		return
	}
	cancel()
	select {
	case <-done:
	case <-time.After(10 * time.Second):
		e.logf("等待引擎退出超时")
	}
	e.tun.close()
}

// Status 返回 client.Status 的 JSON。
func (e *Engine) Status() string {
	defer recoverLog(e)
	b, _ := json.Marshal(e.b.Status())
	return string(b)
}

// Logout 注销本设备（通知服务器并清除令牌）。
func (e *Engine) Logout() (err error) {
	defer recoverErr(&err)
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	return e.b.Logout(ctx)
}

// NetworkChanged 由宿主在网络切换时调用。目前核心每 5 秒自行检测网卡变化，这里只记日志；
// Go 仓库提供 Backend.NetworkChanged 后改为立即重建连接。
func (e *Engine) NetworkChanged() { e.logf("系统报告网络变化") }

// Sleep / Wake 对应 NEPacketTunnelProvider 的 sleep / wake，暂未使用。
func (e *Engine) Sleep() {}
func (e *Engine) Wake()  {}

// TrimMemory 把空闲内存还给系统（收到内存压力通知时调用）。
func (e *Engine) TrimMemory() { debug.FreeOSMemory() }

// Version 返回 Go 运行时版本，用于日志。
func Version() string { return runtime.Version() }

func (e *Engine) logf(format string, args ...any) {
	e.host.Log(fmt.Sprintf(format, args...))
}

// makeTUN 是 client.Options.MakeTUN：第一次由宿主建立系统 VPN，之后断线重连复用同一个 utun。
func (e *Engine) makeTUN(self netip.Addr, prefix netip.Prefix, mtu int) (tun.Device, error) {
	cfg := tunConfig{
		IP: self.String(), Prefix: prefix.String(), MTU: mtu,
		DNS: protocol.MagicDNSIP(prefix).String(), DNSSuffix: protocol.MagicDNSSuffix,
	}
	e.mu.Lock()
	for _, r := range e.routes {
		cfg.Routes = append(cfg.Routes, r.String())
	}
	same := e.tun.dev != nil && e.lastCfg.IP == cfg.IP && e.lastCfg.Prefix == cfg.Prefix && e.lastCfg.MTU == cfg.MTU
	e.mu.Unlock()
	if same {
		return e.tun.view(), nil
	}
	b, _ := json.Marshal(cfg)
	fd, err := e.host.OpenTUN(string(b))
	if err != nil {
		return nil, err
	}
	if err := e.tun.attach(int(fd)); err != nil {
		return nil, err
	}
	e.mu.Lock()
	e.lastCfg = cfg
	e.mu.Unlock()
	go e.host.OnStatus(e.Status())
	return e.tun.view(), nil
}

// onNetMap 收集对端的子网路由，变化时让宿主更新系统路由（iOS 的 includedRoutes）。
func (e *Engine) onNetMap(nm *protocol.NetMap) {
	st, _ := client.LoadState(e.cfg.StatePath)
	var routes []netip.Prefix
	if st == nil || !st.NoAcceptRoutes {
		for _, p := range nm.Peers {
			routes = append(routes, p.Routes...)
		}
	}
	slices.SortFunc(routes, func(a, b netip.Prefix) int { return a.Addr().Compare(b.Addr()) })
	routes = slices.Compact(routes)
	e.mu.Lock()
	changed := !slices.Equal(routes, e.routes)
	e.routes = routes
	opened := e.tun.dev != nil
	e.mu.Unlock()
	if !changed || !opened {
		return
	}
	rs := []string{}
	for _, r := range routes {
		rs = append(rs, r.String())
	}
	b, _ := json.Marshal(rs)
	go func() {
		if err := e.host.UpdateRoutes(string(b)); err != nil {
			e.logf("更新子网路由失败: %v", err)
		}
	}()
}

func recoverErr(err *error) {
	if r := recover(); r != nil {
		*err = fmt.Errorf("内部错误: %v", r)
	}
}

func recoverLog(e *Engine) {
	if r := recover(); r != nil {
		e.logf("内部错误: %v\n%s", r, debug.Stack())
	}
}

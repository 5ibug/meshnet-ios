package mesh

import (
	"errors"
	"os"
	"sync"

	"golang.zx2c4.com/wireguard/tun"
)

// tunHolder 持有系统 VPN 的 utun。
//
// client.Backend 每次断线重连都会重新调用 MakeTUN，并在连接结束时 Close 网卡；
// 而 iOS 的 utun 只能由系统在 setTunnelNetworkSettings 时建立一次。所以这里只读一个真实网卡，
// 每次连接拿到一个"视图"：视图的 Close 只让该视图的 Read 返回错误（让旧的 wireguard 设备退出），
// 不关闭底层 utun。
type tunHolder struct {
	logf func(string, ...any)

	mu      sync.Mutex
	dev     tun.Device
	packets chan []byte
	cur     *tunView
}

var errViewClosed = errors.New("虚拟网卡视图已关闭")

const readBufSize = 2048 // 大于 MTU 1280 + utun 的 4 字节协议头

func (h *tunHolder) attach(fd int) error {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.dev != nil {
		// 系统 VPN 设置变化（IP 变了）时宿主仍返回同一个 utun，继续沿用
		if f := h.dev.File(); f != nil && int(f.Fd()) == fd {
			return nil
		}
		h.dev.Close()
		h.dev = nil
	}
	dev, err := tun.CreateTUNFromFile(os.NewFile(uintptr(fd), "/dev/tun"), 0)
	if err != nil {
		return err
	}
	h.dev = dev
	h.packets = make(chan []byte, 256)
	go h.readLoop(dev, h.packets)
	return nil
}

// readLoop 是唯一读取真实 utun 的 goroutine，读到的包交给当前视图。
func (h *tunHolder) readLoop(dev tun.Device, out chan []byte) {
	bufs := [][]byte{make([]byte, readBufSize)}
	sizes := []int{0}
	const offset = 16 // wireguard-go 写入时会在包前预留头部空间；读取用的偏移由视图处理
	for {
		n, err := dev.Read(bufs, sizes, offset)
		if err != nil {
			h.logf("虚拟网卡读取结束: %v", err)
			close(out)
			return
		}
		for i := 0; i < n; i++ {
			p := make([]byte, sizes[i])
			copy(p, bufs[i][offset:offset+sizes[i]])
			select {
			case out <- p:
			default: // 队列满时丢包，由上层协议重传
			}
		}
	}
}

// view 返回一个新的视图，并关闭之前的视图。
func (h *tunHolder) view() tun.Device {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.cur != nil {
		h.cur.Close()
	}
	v := &tunView{h: h, dev: h.dev, packets: h.packets, closed: make(chan struct{}), events: make(chan tun.Event, 1)}
	v.events <- tun.EventUp
	h.cur = v
	return v
}

func (h *tunHolder) close() {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.cur != nil {
		h.cur.Close()
		h.cur = nil
	}
	if h.dev != nil {
		h.dev.Close()
		h.dev = nil
	}
}

type tunView struct {
	h       *tunHolder
	dev     tun.Device
	packets chan []byte
	closed  chan struct{}
	once    sync.Once
	events  chan tun.Event
}

func (v *tunView) File() *os.File { return v.dev.File() }

func (v *tunView) Read(bufs [][]byte, sizes []int, offset int) (int, error) {
	select {
	case <-v.closed:
		return 0, errViewClosed
	case p, ok := <-v.packets:
		if !ok {
			return 0, os.ErrClosed
		}
		sizes[0] = copy(bufs[0][offset:], p)
		return 1, nil
	}
}

func (v *tunView) Write(bufs [][]byte, offset int) (int, error) {
	select {
	case <-v.closed:
		return 0, errViewClosed
	default:
	}
	return v.dev.Write(bufs, offset)
}

func (v *tunView) MTU() (int, error)       { return v.dev.MTU() }
func (v *tunView) Name() (string, error)   { return v.dev.Name() }
func (v *tunView) Events() <-chan tun.Event { return v.events }
func (v *tunView) BatchSize() int          { return 1 }

func (v *tunView) Close() error {
	v.once.Do(func() {
		close(v.closed)
		close(v.events)
	})
	return nil
}

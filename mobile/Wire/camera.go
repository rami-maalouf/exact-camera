package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"slices"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/knallli/alpha2go/ptpip"
	"golang.org/x/crypto/ssh"
)

const (
	maxSettings       = 4 << 20
	commandTimeout    = 4 * time.Second
	connectionTimeout = 10 * time.Second
)

// preserve a small, stable error vocabulary across the language boundary.
// never return network messages, which can include a stream url or username.
var (
	errAddress     = errors.New("address")
	errCamera      = errors.New("unsupported camera")
	errProtocol    = errors.New("remote mode")
	errUnavailable = errors.New("unavailable")
	errPreview     = errors.New("preview")
	errAuth        = errors.New("credentials")
	errLimit       = errors.New("size")
	errClosed      = errors.New("closed")
)

func status(err error) int32 {
	var mismatch *ptpip.FingerprintMismatchError
	var refused *ptpip.InitFailError
	var response *ptpip.Error
	switch {
	case err == nil:
		return 0
	case errors.Is(err, errAddress):
		return 1
	case errors.Is(err, errCamera):
		return 2
	case errors.Is(err, errProtocol), errors.As(err, &refused):
		return 3
	case errors.As(err, &mismatch):
		return 4
	case errors.Is(err, errAuth), errors.Is(err, ptpip.ErrSSHAuth):
		return 5
	case errors.Is(err, syscall.EPERM), errors.Is(err, syscall.EACCES):
		return 6
	case ptpip.IsCode(err, ptpip.RespDeviceBusy):
		return 7
	case errors.Is(err, errUnavailable), errors.As(err, &response):
		return 8
	case errors.Is(err, errPreview):
		return 9
	case errors.Is(err, errLimit):
		return 10
	default:
		return 11
	}
}

type login struct {
	user, password, fingerprint string
	port                        int
}

type identity struct {
	Model             string `json:"model"`
	Firmware          string `json:"firmware"`
	Movie             bool   `json:"movie"`
	SeparateMovieStop bool   `json:"separateMovieStop"`
	Peer              string `json:"peer"`
}

type camera struct {
	ptp         *ptpip.Client
	tunnel      *ptpip.SSHDialer
	info        identity
	lifetime    context.Context
	cancel      context.CancelFunc
	frameLock   sync.Mutex
	preview     *ptpip.SonyLiveView
	stopPreview context.CancelFunc
}

func validHost(host string) bool {
	ip, err := netip.ParseAddr(host)
	return err == nil && ip.Is4() && (ip.IsPrivate() || ip.IsLinkLocalUnicast() || (loopbackTests && host == "127.0.0.1"))
}

// read the advertised key for comparison with the camera, then terminate the
// handshake before authentication. the confirmed key is pinned on every dial.
func fingerprint(addr string) (string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), commandTimeout)
	defer cancel()
	var d net.Dialer
	raw, err := d.DialContext(ctx, "tcp", addr)
	if err != nil {
		return "", err
	}
	defer raw.Close()
	raw.SetDeadline(time.Now().Add(commandTimeout))
	var result string
	stop := errors.New("key received")
	_, _, _, err = ssh.NewClientConn(raw, addr, &ssh.ClientConfig{
		HostKeyCallback: func(_ string, _ net.Addr, key ssh.PublicKey) error {
			result = ssh.FingerprintSHA256(key)
			return stop
		},
	})
	if !errors.Is(err, stop) || result == "" {
		return "", errProtocol
	}
	return result, nil
}

func connect(addr string, guid [16]byte, auth *login) (*camera, error) {
	return connectCamera(addr, guid, auth, "60152")
}

func connectCamera(addr string, guid [16]byte, auth *login, previewPort string) (*camera, error) {
	ctx, cancel := context.WithTimeout(context.Background(), connectionTimeout)
	defer cancel()
	host, port, err := net.SplitHostPort(addr)
	if err != nil {
		return nil, errAddress
	}
	var tunnel *ptpip.SSHDialer
	dial := (&net.Dialer{Timeout: commandTimeout, KeepAlive: 10 * time.Second}).DialContext
	if auth != nil {
		if auth.user == "" || auth.password == "" || auth.fingerprint == "" {
			return nil, errAuth
		}
		tunnel = ptpip.NewSSHDialer(ptpip.SSHConfig{
			User: auth.user, Password: auth.password, Fingerprint: auth.fingerprint, Port: auth.port,
		})
		dial = tunnel.DialContext
	}
	c := &camera{tunnel: tunnel}
	c.lifetime, c.cancel = context.WithCancel(context.Background())
	// a preview url cannot redirect the app to a different device or service.
	opts := ptpip.Options{Name: "Camera Deck", GUID: guid, IOTimeout: commandTimeout,
		DialContext: func(ctx context.Context, network, target string) (net.Conn, error) {
			h, p, err := net.SplitHostPort(target)
			if err != nil || h != host || (p != port && p != previewPort) {
				return nil, errAddress
			}
			return dial(ctx, network, target)
		},
	}
	ready := false
	defer func() {
		if !ready {
			c.close()
		}
	}()
	c.ptp, err = ptpip.Dial(ctx, addr, opts)
	if err != nil {
		return nil, err
	}
	info, err := c.ptp.GetDeviceInfo(ctx)
	if err != nil {
		return nil, err
	}
	model := strings.TrimSpace(info.Model)
	if !strings.HasPrefix(strings.ToLower(strings.TrimSpace(info.Manufacturer)), "sony") || model == "" {
		return nil, errCamera
	}
	if err := c.ptp.OpenSession(ctx, 1); err != nil {
		return nil, err
	}
	ext, err := c.ptp.SonyHandshake(ctx)
	if err != nil {
		return nil, err
	}
	if ext.ProtocolVersion != 300 || len(ext.Properties) == 0 {
		return nil, errProtocol
	}
	// never surface or store the serial. only use this token to recognize a
	// reconnect to the same body within the running session.
	peer := sha256.Sum256([]byte(fmt.Sprintf("%x/%s/%s", c.ptp.ResponderGUID, model, info.SerialNumber)))
	baseModel, _, _ := strings.Cut(strings.ToUpper(model), " · ")
	c.info = identity{Model: model, Firmware: strings.TrimSpace(info.DeviceVersion),
		SeparateMovieStop: baseModel == "ZV-E10M2" || baseModel == "ZV-E10 II",
		Movie:             slices.Contains(ext.Controls, ptpip.SonyCtlMovie), Peer: hex.EncodeToString(peer[:])}
	ready = true
	return c, nil
}

func (c *camera) close() {
	c.cancel()
	if c.ptp != nil {
		ctx, cancel := context.WithTimeout(context.Background(), time.Second)
		defer cancel()
		_ = c.ptp.CloseSession(ctx)
		_ = c.ptp.Close()
	}
	if c.tunnel != nil {
		_ = c.tunnel.Close()
	}
}

// cap settings independently of the per-packet bound in the ptp library.
type settingsBuffer struct{ bytes.Buffer }

func (b *settingsBuffer) Write(p []byte) (int, error) {
	if len(p) > maxSettings-b.Len() {
		return 0, errLimit
	}
	return b.Buffer.Write(p)
}

func (c *camera) read() ([]byte, error) {
	ctx, cancel := context.WithTimeout(c.lifetime, commandTimeout)
	defer cancel()
	var b settingsBuffer
	_, err := c.ptp.Transaction(ctx, ptpip.OpSonyGetAllExtDevicePropInfo, []uint32{0}, nil, &b)
	if err != nil {
		return nil, err
	}
	return b.Bytes(), nil
}

func (c *camera) write(code uint16, payload []byte) error {
	// swift checks the actual descriptor and current choices again on every
	// change. limit this boundary to the supported camera controls.
	switch code {
	case 0xd25a, 0xd286, 0xd0da:
		if len(payload) != 1 {
			return errUnavailable
		}
	case 0x5007, 0x5005, 0x500a, 0x5010:
		if len(payload) != 2 {
			return errUnavailable
		}
	case 0x500e, 0xd20d, 0xd21e:
		if len(payload) != 4 {
			return errUnavailable
		}
	default:
		return errUnavailable
	}
	ctx, cancel := context.WithTimeout(c.lifetime, commandTimeout)
	defer cancel()
	_, err := c.ptp.Transaction(ctx, ptpip.OpSonySetExtDevicePropValue, []uint32{uint32(code)}, payload, nil)
	return err
}

func (c *camera) movie(start bool) error {
	if !c.info.Movie {
		return errUnavailable
	}
	ctx, cancel := context.WithTimeout(c.lifetime, commandTimeout)
	defer cancel()
	// the zv-e10 ii uses down for start and up for stop. sending both
	// together can end a clip immediately. other bodies can use a toggle.
	if c.info.SeparateMovieStop {
		return c.ptp.SonyButton(ctx, ptpip.SonyCtlMovie, start)
	}
	return c.ptp.SonyToggleMovie(ctx)
}

func (c *camera) nextFrame() ([]byte, error) {
	c.frameLock.Lock()
	defer c.frameLock.Unlock()
	if c.lifetime.Err() != nil {
		return nil, errClosed
	}
	if c.preview == nil {
		ctx, cancel := context.WithCancel(c.lifetime)
		timer := time.AfterFunc(6*time.Second, cancel)
		live, err := c.ptp.SonyOpenLiveView(ctx)
		timer.Stop()
		if err != nil {
			cancel()
			return nil, errPreview
		}
		c.preview, c.stopPreview = live, cancel
	}
	timer := time.AfterFunc(4*time.Second, c.stopPreview)
	defer timer.Stop()
	// metadata-only frames are valid while the camera changes modes.
	for {
		f, err := c.preview.Next()
		if err != nil {
			c.stopPreview()
			_ = c.preview.Close()
			c.preview = nil
			return nil, errPreview
		}
		if len(f.JPEG) != 0 {
			if !bytes.HasPrefix(f.JPEG, []byte{0xff, 0xd8}) {
				return nil, errPreview
			}
			return f.JPEG, nil
		}
	}
}

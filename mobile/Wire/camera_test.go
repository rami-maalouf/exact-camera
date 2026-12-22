package main

import (
	"bytes"
	"encoding/binary"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"strconv"
	"sync"
	"testing"
	"time"

	"github.com/knallli/alpha2go/ptpip"
	"github.com/knallli/alpha2go/ptpip/ptpiptest"
)

func serve(t *testing.T, opts ptpiptest.Options) *ptpiptest.Server {
	t.Helper()
	opts.Dir = t.TempDir()
	s, err := ptpiptest.Start(opts)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(s.Close)
	return s
}

func body(t *testing.T, addr string, auth *login) *camera {
	t.Helper()
	c, err := connect(addr, [16]byte{1}, auth)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(c.close)
	return c
}

func TestHostScope(t *testing.T) {
	for _, host := range []string{"10.0.1.20", "172.16.0.1", "192.168.122.1", "169.254.10.4"} {
		if !validHost(host) {
			t.Errorf("invalid %s", host)
		}
	}
	if validHost("127.0.0.1") != loopbackTests || (authPort("127.0.0.1") == 15742) != loopbackTests || authPort("192.168.0.2") != 22 {
		t.Fatal("fixture must be restricted to simulator loopback")
	}
	for _, host := range []string{"", "255.255.255.255", "172.32.0.1", "example.com", "127.0.0.2", "0.0.0.0", "192.168.0.1:22", "224.0.0.1", "::1"} {
		if validHost(host) {
			t.Errorf("accepted %s", host)
		}
	}
}

func TestDirect(t *testing.T) {
	aperture := ptpip.SonyProp{Code: 0x5007, Type: 4, Writable: true, Enabled: 1, Current: ptpip.SonyValue{Int: 560},
		Form: 2, Settable: []ptpip.SonyValue{{Int: 560}, {Int: 630}}, Readable: []ptpip.SonyValue{{Int: 560}, {Int: 630}}}
	s := serve(t, ptpiptest.Options{A6700: true, Model: "ZV-E10M2", Props: []ptpip.SonyProp{aperture}})
	c := body(t, s.Addr(), nil)
	if c.info.Model != "ZV-E10M2" || c.info.Peer == "" || c.info.Movie {
		t.Fatalf("wrong metadata: %+v", c.info)
	}
	assertCurrent := func(v int64) {
		t.Helper()
		aperture.Current.Int = v
		data, err := c.read()
		if err != nil || !bytes.Equal(data, ptpip.EncodeSonyProps([]ptpip.SonyProp{aperture})) {
			t.Fatalf("snapshot %v: %v", v, err)
		}
	}
	assertCurrent(560)
	for _, v := range []int64{630, 560} {
		if err := c.write(0x5007, binary.LittleEndian.AppendUint16(nil, uint16(v))); err != nil {
			t.Fatal(err)
		}
		assertCurrent(v)
	}
	if err := c.write(0x5007, []byte{1}); !errors.Is(err, errUnavailable) {
		t.Fatal("wrong size accepted")
	}
	if err := c.write(0xd222, []byte{1, 0}); !errors.Is(err, errUnavailable) {
		t.Fatal("unrelated write accepted")
	}
	if err := c.movie(true); !errors.Is(err, errUnavailable) {
		t.Fatal("missing movie support")
	}
	c.info.Movie = true
	if err := c.movie(true); err != nil {
		t.Fatal(err)
	}
	if calls := s.Controls(); len(calls) != 1 || calls[0].Value != 2 {
		t.Fatal("starting a movie must not also stop it", calls)
	}
	if err := c.movie(false); err != nil {
		t.Fatal(err)
	}
	calls := s.Controls()
	if len(calls) != 2 || calls[0].Value != 2 || calls[1].Value != 1 || calls[0].Code != 0xd2c8 || calls[1].Code != 0xd2c8 {
		t.Fatal(calls)
	}
	if s.Xfer9212.Load() != 0 || len(s.Deletes()) != 0 || len(s.Uploads()) != 0 {
		t.Fatal("accessed media")
	}
	s.DropConnections()
	if _, err := c.read(); err == nil {
		t.Fatal("stale success after disconnect")
	}
}

func TestMovieToggle(t *testing.T) {
	s := serve(t, ptpiptest.Options{A6700: true, Model: "ILCE-6700"})
	c := body(t, s.Addr(), nil)
	c.info.Movie = true
	if err := c.movie(true); err != nil {
		t.Fatal(err)
	}
	if calls := s.Controls(); len(calls) != 2 || calls[0].Value != 2 || calls[1].Value != 1 {
		t.Fatal("expected a button press and release on the toggle body", calls)
	}
}

func TestSecure(t *testing.T) {
	s := serve(t, ptpiptest.Options{A6700: true})
	tunnel, err := ptpiptest.StartSSH("fixture", "local-fixture-only", s.Addr())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(tunnel.Close)
	_, port, err := net.SplitHostPort(tunnel.Addr())
	if err != nil {
		t.Fatal(err)
	}
	p, _ := strconv.Atoi(port)
	pin, err := fingerprint(tunnel.Addr())
	if err != nil || pin != "SHA256:"+tunnel.Fingerprint || tunnel.AuthAttempts.Load() != 0 {
		t.Fatal("host key check", err)
	}
	auth := &login{user: "fixture", password: "local-fixture-only", fingerprint: pin + "bad", port: p}
	if _, err := connect(s.Addr(), [16]byte{2}, auth); status(err) != 4 || tunnel.AuthAttempts.Load() != 0 {
		t.Fatal("untrusted endpoint", err)
	}
	auth.fingerprint = pin
	c := body(t, s.Addr(), auth)
	if b, err := c.read(); err != nil || len(b) == 0 {
		t.Fatal(err)
	}
	if tunnel.AuthAttempts.Load() != 1 {
		t.Fatal("expected one shared tunnel")
	}
}

func TestRefused(t *testing.T) {
	s := serve(t, ptpiptest.Options{RefuseInit: true})
	if _, err := connect(s.Addr(), [16]byte{2}, nil); status(err) != 3 {
		t.Fatal("refusal", err)
	}
}

func TestLiveView(t *testing.T) {
	jpeg := []byte{0xff, 0xd8, 0, 7, 1, 0xff, 0xd9}
	sent := make(chan struct{})
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.RequestURI() != "/liveviewstream?test=1" {
			t.Error("lost stream path")
		}
		for _, n := range []uint32{16, uint32(len(jpeg)), 16 + uint32(len(jpeg)), 2} {
			binary.Write(w, binary.LittleEndian, n)
		}
		w.Write(jpeg)
		w.Write([]byte{1, 2})
		w.(http.Flusher).Flush()
		close(sent)
		<-r.Context().Done()
	}))
	defer server.Close()
	_, port, err := net.SplitHostPort(server.Listener.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	prop := ptpip.SonyProp{Code: 0xd278, Type: 0xffff, Enabled: 2, Current: ptpip.SonyValue{Str: "http://localhost:" + port + "/liveviewstream?test=1", NoNUL: true}}
	s := serve(t, ptpiptest.Options{A6700: true, Props: []ptpip.SonyProp{prop}})
	c, err := connectCamera(s.Addr(), [16]byte{1}, nil, port)
	if err != nil {
		t.Fatal(err)
	}
	var once sync.Once
	defer once.Do(c.close)
	data, err := c.nextFrame()
	if err != nil || !bytes.Equal(data, jpeg) {
		t.Fatal("preview", err)
	}
	<-sent
	done := make(chan error)
	go func() { _, err := c.nextFrame(); done <- err }()
	if _, err := c.read(); err != nil {
		t.Fatal("controls blocked by stream", err)
	}
	once.Do(c.close)
	select {
	case err := <-done:
		if err == nil {
			t.Fatal("stale preview")
		}
	case <-time.After(2 * time.Second):
		t.Fatal("preview outlived connection")
	}
}

func TestErrorBoundaries(t *testing.T) {
	b := settingsBuffer{}
	if _, err := b.Write(make([]byte, maxSettings+1)); status(err) != 10 || b.Len() != 0 {
		t.Fatal("unbounded snapshot")
	}
	for _, entry := range []struct {
		err  error
		code int32
	}{
		{nil, 0}, {errAddress, 1}, {errCamera, 2}, {errProtocol, 3}, {errAuth, 5}, {errUnavailable, 8},
		{&ptpip.Error{Code: ptpip.RespDeviceBusy}, 7}, {errPreview, 9}, {errClosed, 11},
	} {
		err := entry.err
		if err != nil {
			err = fmt.Errorf("wrapped: %w", err)
		}
		if got := status(err); got != entry.code {
			t.Errorf("status(%v) = %d", entry.err, got)
		}
	}
}

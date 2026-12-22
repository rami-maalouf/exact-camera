package main

import (
	"bytes"
	"encoding/binary"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strconv"
	"testing"

	"github.com/knallli/alpha2go/ptpip"
	"github.com/knallli/alpha2go/ptpip/ptpiptest"
)

func TestAuthenticatedPreviewAndAperture(t *testing.T) {
	jpeg := []byte{0xff, 0xd8, 0, 55, 0xff, 0xd9}
	preview := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.RequestURI() != "/liveviewstream?test=2" {
			t.Error("stream uri")
		}
		binary.Write(w, binary.LittleEndian, []uint32{16, uint32(len(jpeg)), 0, 0})
		w.Write(jpeg)
		w.(http.Flusher).Flush()
		<-r.Context().Done()
	}))
	t.Cleanup(preview.Close)
	stops := []ptpip.SonyValue{{Int: 560}, {Int: 630}}
	props := []ptpip.SonyProp{
		{Code: 0xd278, Type: 0xffff, Enabled: 2, Current: ptpip.SonyValue{Str: "http://localhost:60152/liveviewstream?test=2", NoNUL: true}},
		{Code: 0x5007, Type: 4, Writable: true, Enabled: 1, Current: stops[0], Form: 2, Settable: stops, Readable: stops},
	}
	fixture := serve(t, ptpiptest.Options{A6700: true, Model: "Test", Props: props})
	// the ssh fixture has one fixed loopback target. route the first two
	// channels to the ptp fixture, and the third to the live-view fixture.
	channels, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { channels.Close() })
	go func() {
		for _, address := range []string{fixture.Addr(), fixture.Addr(), preview.Listener.Addr().String()} {
			src, err := channels.Accept()
			if err != nil {
				return
			}
			dst, err := net.Dial("tcp4", address)
			if err != nil {
				src.Close()
				return
			}
			go func() { io.Copy(src, dst); src.Close() }()
			go func() { io.Copy(dst, src); dst.Close() }()
		}
	}()
	tunnel, err := ptpiptest.StartSSH("fixture", "test-only", channels.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(tunnel.Close)
	_, port, _ := net.SplitHostPort(tunnel.Addr())
	p, _ := strconv.Atoi(port)
	pin, err := fingerprint(tunnel.Addr())
	if err != nil || pin != "SHA256:"+tunnel.Fingerprint || tunnel.AuthAttempts.Load() != 0 {
		t.Fatal("key check", err)
	}
	c := body(t, fixture.Addr(), &login{user: "fixture", password: "test-only", fingerprint: pin, port: p})
	data, err := c.nextFrame()
	if err != nil || !bytes.Equal(data, jpeg) {
		t.Fatal("live frame", err)
	}
	for _, stop := range []ptpip.SonyValue{stops[1], stops[0]} {
		if err := c.write(0x5007, binary.LittleEndian.AppendUint16(nil, uint16(stop.Int))); err != nil {
			t.Fatal(err)
		}
		props[1].Current = stop
		actual, err := c.read()
		if err != nil || !bytes.Equal(actual, ptpip.EncodeSonyProps(props)) {
			t.Fatal("aperture readback", err)
		}
	}
	if tunnel.AuthAttempts.Load() != 1 {
		t.Fatal("channels did not share one session")
	}
}

func TestMissingPreviewPreservesControls(t *testing.T) {
	fixture := serve(t, ptpiptest.Options{A6700: true})
	c := body(t, fixture.Addr(), nil)
	for range 3 {
		if _, err := c.nextFrame(); status(err) != 9 {
			t.Fatalf("preview unavailable: %v", err)
		}
	}
	if data, err := c.read(); err != nil || len(data) == 0 {
		t.Fatal("no data after preview failure", err)
	}
}

func TestCameraCannotSelectAnotherService(t *testing.T) {
	metadata := ptpip.SonyProp{Code: 0xd278, Type: 0xffff, Enabled: 2, Current: ptpip.SonyValue{Str: "http://localhost:22/liveviewstream", NoNUL: true}}
	fixture := serve(t, ptpiptest.Options{A6700: true, Props: []ptpip.SonyProp{metadata}})
	c := body(t, fixture.Addr(), nil)
	if _, err := c.nextFrame(); status(err) != 9 {
		t.Fatalf("unexpected stream: %v", err)
	}
	if data, err := c.read(); err != nil || len(data) == 0 {
		t.Fatal("lost valid control session", err)
	}
}

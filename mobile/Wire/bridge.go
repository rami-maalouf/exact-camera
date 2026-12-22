package main

// #include "CameraWire.h"
import "C"

import (
	"encoding/hex"
	"encoding/json"
	"net"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"unsafe"
)

// the simulator's fake camera never shares a listener with macos remote login.
func authPort(host string) int {
	if loopbackTests && host == "127.0.0.1" {
		return 15742
	}
	return 22
}

// the preview and the controls have independent callers. removing a handle
// prevents new work while any in-flight call retains its own reference.
var sessions sync.Map
var serial atomic.Uint64

func find(id C.uint64_t) *camera {
	c, _ := sessions.Load(uint64(id))
	cam, _ := c.(*camera)
	return cam
}

func reply(data []byte, err error) C.DeckReply {
	r := C.DeckReply{status: C.int32_t(status(err))}
	if err == nil && len(data) != 0 {
		r.bytes = C.CBytes(data)
		r.count = C.int32_t(len(data))
	}
	return r
}

//export deck_fingerprint
func deck_fingerprint(address *C.char) C.DeckReply {
	host := C.GoString(address)
	if !validHost(host) {
		return reply(nil, errAddress)
	}
	key, err := fingerprint(net.JoinHostPort(host, strconv.Itoa(authPort(host))))
	return reply([]byte(key), err)
}

//export deck_open
func deck_open(address, identifier, username, password, pin *C.char) C.DeckReply {
	host := C.GoString(address)
	guid, err := hex.DecodeString(strings.ReplaceAll(C.GoString(identifier), "-", ""))
	if !validHost(host) || err != nil || len(guid) != 16 {
		return reply(nil, errAddress)
	}
	var auth *login
	if username != nil || password != nil || pin != nil {
		auth = &login{user: C.GoString(username), password: C.GoString(password), fingerprint: C.GoString(pin), port: authPort(host)}
	}
	c, err := connect(net.JoinHostPort(host, "15740"), [16]byte(guid), auth)
	if err != nil {
		return reply(nil, err)
	}
	meta, err := json.Marshal(c.info)
	if err != nil {
		c.close()
		return reply(nil, errProtocol)
	}
	r := reply(meta, nil)
	id := serial.Add(1)
	sessions.Store(id, c)
	r.handle = C.uint64_t(id)
	return r
}

//export deck_read
func deck_read(id C.uint64_t) C.DeckReply {
	if c := find(id); c != nil {
		return reply(c.read())
	}
	return reply(nil, errClosed)
}

//export deck_write
func deck_write(id C.uint64_t, code C.uint16_t, ptr unsafe.Pointer, size C.int32_t) C.DeckReply {
	if ptr == nil || size < 1 || size > 4 {
		return reply(nil, errUnavailable)
	}
	if c := find(id); c != nil {
		return reply(nil, c.write(uint16(code), C.GoBytes(ptr, C.int(size))))
	}
	return reply(nil, errClosed)
}

//export deck_movie
func deck_movie(id C.uint64_t, start C.uint8_t) C.DeckReply {
	if start > 1 {
		return reply(nil, errUnavailable)
	}
	if c := find(id); c != nil {
		return reply(nil, c.movie(start == 1))
	}
	return reply(nil, errClosed)
}

//export deck_frame
func deck_frame(id C.uint64_t) C.DeckReply {
	if c := find(id); c != nil {
		return reply(c.nextFrame())
	}
	return reply(nil, errClosed)
}

//export deck_close
func deck_close(id C.uint64_t) {
	if c, ok := sessions.LoadAndDelete(uint64(id)); ok {
		c.(*camera).close()
	}
}

func main() {}

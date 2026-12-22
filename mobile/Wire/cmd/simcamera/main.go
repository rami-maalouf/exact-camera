// loopback integration fixture for the ios simulator. it is a separate
// executable and is never linked into camera deck.
package main

import (
	"bytes"
	"encoding/binary"
	"flag"
	"fmt"
	"image"
	"image/color"
	"image/jpeg"
	"io"
	"log"
	"net"
	"net/http"
	"sync"
	"time"

	"github.com/knallli/alpha2go/ptpip"
)

var little = binary.LittleEndian

type camera struct {
	mu          sync.Mutex
	values      map[uint16]int64
	modeChanged time.Time
}

func main() {
	log.SetFlags(log.Ltime | log.Lmicroseconds)
	home := flag.Bool("home", false, "serve the simulated home wi-fi sign-in on loopback")
	flag.Parse()
	commands, err := net.Listen("tcp4", "127.0.0.1:15740")
	if err != nil {
		log.Fatal(err)
	}
	defer commands.Close()
	frames, err := net.Listen("tcp4", "127.0.0.1:60152")
	if err != nil {
		log.Fatal(err)
	}
	defer frames.Close()
	go func() { log.Print(http.Serve(frames, http.HandlerFunc(chart))) }()
	if *home {
		if err := startHome(); err != nil {
			log.Fatal(err)
		}
	}
	c := camera{values: map[uint16]int64{
		0xd25a: 0, 0xd21d: 0, 0xd218: 84, 0x500e: 0x78051, 0x5007: 560, 0xd20d: 0x1003c,
		0xd21e: 400, 0x5010: 0, 0x5005: 2, 0x500a: 0x8004, 0xd286: 5, 0xd0da: 2,
	}}
	log.Print("simulated camera ready on loopback")
	for {
		conn, err := commands.Accept()
		if err != nil {
			log.Fatal(err)
		}
		go c.session(conn)
	}
}

func read(conn net.Conn) (uint32, []byte) {
	var header [8]byte
	if _, err := io.ReadFull(conn, header[:]); err != nil {
		return 0, nil
	}
	length := little.Uint32(header[:])
	if length < 8 || length > 4096 {
		return 0, nil
	}
	payload := make([]byte, length-8)
	if _, err := io.ReadFull(conn, payload); err != nil {
		return 0, nil
	}
	return little.Uint32(header[4:]), payload
}

func send(conn net.Conn, kind uint32, data []byte) {
	out := little.AppendUint32(nil, uint32(len(data)+8))
	out = little.AppendUint32(out, kind)
	conn.Write(append(out, data...))
}

func (c *camera) session(conn net.Conn) {
	defer conn.Close()
	typ, _ := read(conn)
	switch typ {
	case 1:
		ack := little.AppendUint32(nil, 1)
		ack = append(ack, []byte("CameraDeckSim001")...)
		ack = append(ack, 'S', 0, 'I', 0, 'M', 0, 0, 0)
		send(conn, 2, little.AppendUint32(ack, 0x10000))
	case 3:
		send(conn, 4, nil)
		io.Copy(io.Discard, conn)
		return
	default:
		return
	}
	for {
		typ, p := read(conn)
		if typ != 6 || len(p) < 10 {
			return
		}
		op := little.Uint16(p[4:])
		tx := little.Uint32(p[6:])
		var arg uint32
		if len(p) >= 14 {
			arg = little.Uint32(p[10:])
		}
		var input []byte
		if little.Uint32(p) == 2 {
			if kind, _ := read(conn); kind != 9 {
				return
			}
			kind, end := read(conn)
			if kind != 12 || len(end) < 4 || little.Uint32(end) != tx {
				return
			}
			input = end[4:]
		}
		status, output := c.handle(op, arg, input)
		if output != nil {
			send(conn, 9, little.AppendUint64(little.AppendUint32(nil, tx), uint64(len(output))))
			send(conn, 12, append(little.AppendUint32(nil, tx), output...))
		}
		send(conn, 7, little.AppendUint32(little.AppendUint16(nil, status), tx))
		if op == 0x1003 {
			return
		}
	}
}

func (c *camera) handle(op uint16, arg uint32, input []byte) (uint16, []byte) {
	c.mu.Lock()
	defer c.mu.Unlock()
	const ok = 0x2001
	switch op {
	case 0x1001:
		info := ptpip.DeviceInfo{StandardVersion: 100, Manufacturer: "Sony Corporation", Model: "ZV-E10M2 · Sim", SerialNumber: "SIM", DeviceVersion: "1.02",
			Operations: []uint16{0x1001, 0x1002, 0x1003, 0x9201, 0x9202, 0x9205, 0x9207, 0x9209}}
		return ok, ptpip.EncodeDeviceInfo(&info)
	case 0x1002, 0x1003, 0x9201:
		log.Printf("session operation %04x %d", op, arg)
		return ok, nil
	case 0x9202:
		out := little.AppendUint16(nil, 300)
		out = little.AppendUint32(out, uint32(len(c.values)))
		for key := range c.values {
			out = little.AppendUint16(out, key)
		}
		out = little.AppendUint32(out, 1)
		return ok, little.AppendUint16(out, 0xd2c8)
	case 0x9209:
		return ok, ptpip.EncodeSonyProps(c.properties())
	case 0x9205:
		for _, p := range c.properties() {
			if uint32(p.Code) != arg || !p.Writable {
				continue
			}
			v, err := ptpip.DecodeSonyValue(p.Type, input)
			if err != nil {
				return 0x201d, nil
			}
			for _, stop := range p.Settable {
				if v.Int == stop.Int {
					switch arg {
					case 0x500e:
						c.modeChanged = time.Now()
					case 0x5007, 0xd20d, 0xd21e, 0x5010:
						if time.Since(c.modeChanged) < 500*time.Millisecond {
							return 0x2019, nil
						}
					}
					log.Printf("write %04x %d -> %d", arg, c.values[p.Code], v.Int)
					c.values[p.Code] = v.Int
					return ok, nil
				}
			}
		}
		return 0x200f, nil
	case 0x9207:
		if arg != 0xd2c8 || len(input) != 2 {
			return 0x201d, nil
		}
		v := little.Uint16(input)
		if v == 2 {
			c.values[0xd21d] = 1
		} else if v == 1 {
			c.values[0xd21d] = 0
		} else {
			return 0x201d, nil
		}
		log.Printf("movie %d, recording=%d", v, c.values[0xd21d])
		return ok, nil
	}
	return 0x2005, nil
}

func (c *camera) properties() []ptpip.SonyProp {
	var out []ptpip.SonyProp
	add := func(code, typ uint16, write bool, stops ...int64) {
		p := ptpip.SonyProp{Code: code, Type: typ, Enabled: 2, Current: ptpip.SonyValue{Int: c.values[code]}}
		if write {
			p.Writable = true
			p.Enabled = 1
			p.Form = 2
			for _, s := range stops {
				p.Settable = append(p.Settable, ptpip.SonyValue{Int: s})
			}
			p.Readable = p.Settable
		}
		out = append(out, p)
	}
	remote := c.values[0xd25a] == 1
	mode := c.values[0x500e]
	idle := c.values[0xd21d] == 0
	add(0xd25a, 2, true, 0, 1)
	add(0xd21d, 2, false)
	add(0xd218, 2, false)
	add(0x500e, 6, remote && idle, 0x78050, 0x78051, 0x78052, 0x78053, 0x78054, 1)
	add(0x5007, 4, remote && (mode == 0x78051 || mode == 0x78053), 180, 200, 220, 250, 280, 320, 350, 400, 450, 500, 560, 630, 710, 800, 900, 1000, 1100, 1300, 1400, 1600)
	var shutter []int64
	for _, v := range []int64{24, 25, 30, 40, 50, 60, 80, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000, 1250, 1600, 2000, 2500, 3200, 4000} {
		shutter = append(shutter, 65536+v)
	}
	add(0xd20d, 6, remote && (mode == 0x78052 || mode == 0x78053), shutter...)
	add(0xd21e, 6, remote && mode != 0x78054, 0xffffff, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000, 1250, 1600, 2000, 2500, 3200, 4000, 5000, 6400)
	add(0x5010, 3, remote && mode != 0x78054 && (mode != 0x78053 || c.values[0xd21e] == 0xffffff), -2000, -1700, -1300, -1000, -700, -300, 0, 300, 700, 1000, 1300, 1700, 2000)
	add(0x5005, 4, remote, 2, 4, 0x8010, 0x8011, 6, 0x8012)
	add(0x500a, 4, remote, 0x8004, 1)
	add(0xd286, 2, remote && idle, 5, 3, 7)
	add(0xd0da, 2, remote && idle, 1, 2, 3)
	return append(out, ptpip.SonyProp{Code: 0xd278, Type: 0xffff, Enabled: 2, Current: ptpip.SonyValue{Str: "http://localhost:60152/liveviewstream?fixture=1", NoNUL: true}})
}

func chart(w http.ResponseWriter, r *http.Request) {
	if r.URL.Path != "/liveviewstream" {
		http.NotFound(w, r)
		return
	}
	img := image.NewRGBA(image.Rect(0, 0, 768, 512))
	colors := []color.RGBA{{219, 222, 226, 255}, {244, 196, 80, 255}, {90, 195, 203, 255}, {102, 177, 121, 255}, {197, 114, 160, 255}, {212, 83, 78, 255}, {71, 105, 174, 255}}
	for y := range 512 {
		for x := range 768 {
			v := colors[x*len(colors)/768]
			if y > 365 {
				shade := byte(25 + x/4)
				v = color.RGBA{shade, shade, shade, 255}
			}
			if y < 40 || y > 470 {
				v = color.RGBA{11, 15, 23, 255}
			}
			img.SetRGBA(x, y, v)
		}
	}
	var frames [12][]byte
	for i := range frames {
		for y := range 484 {
			if y < 480 {
				continue
			}
			for x := range 768 {
				shade := byte(40)
				if x/64 == i {
					shade = 245
				}
				img.SetRGBA(x, y, color.RGBA{shade, shade, shade, 255})
			}
		}
		var jpg bytes.Buffer
		jpeg.Encode(&jpg, img, &jpeg.Options{Quality: 88})
		var header bytes.Buffer
		binary.Write(&header, little, []uint32{16, uint32(jpg.Len()), uint32(16 + jpg.Len()), 0})
		frames[i] = append(header.Bytes(), jpg.Bytes()...)
	}
	log.Print("preview opened")
	w.Header().Set("Content-Type", "application/octet-stream")
	ticker := time.NewTicker(time.Second / 12)
	defer ticker.Stop()
	for i := 0; ; i++ {
		select {
		case <-r.Context().Done():
			return
		case <-ticker.C:
			if _, err := w.Write(frames[i%len(frames)]); err != nil {
				return
			}
			w.(http.Flusher).Flush()
			if i == 0 {
				fmt.Println("sent first jpeg")
			}
		}
	}
}

package stationd

import (
	"context"
	"crypto/rand"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"sync"
	"time"
)

const (
	remoteScrcpyServerPath = "/data/local/tmp/phonestation-scrcpy-4.1.jar"
	scrcpyServerVersion    = "4.1"
	maxControlPacket       = 4096
)

// LocalScreenOptions configures a local adb-backed native screen bridge.
type LocalScreenOptions struct {
	AdbAddr    string
	Serial     string
	ServerPath string
	MaxSize    int
	MaxFPS     int
	BitRate    int
}

// LocalScreenBridge bridges scrcpy-server 4.1 over local adb to one loopback TCP client
// using the exact length-prefixed native ScreenPacket wire format (video + audio + control).
type LocalScreenBridge struct {
	Addr   string
	cancel context.CancelFunc
	done   chan error
	ln     net.Listener
}

// Close tears down the listener, adb sockets, and remote scrcpy-server session.
func (b *LocalScreenBridge) Close() error {
	if b == nil {
		return nil
	}
	b.cancel()
	_ = b.ln.Close()
	return nil
}

// Wait blocks until the bridge session ends.
func (b *LocalScreenBridge) Wait() error {
	if b == nil {
		return nil
	}
	return <-b.done
}

// StartLocalScreen pushes scrcpy-server 4.1 if needed, starts it over adb, connects the
// video/audio/control abstract sockets, and listens on 127.0.0.1:0 for one native client.
func StartLocalScreen(parent context.Context, opts LocalScreenOptions) (*LocalScreenBridge, error) {
	if !serialOK(opts.Serial) {
		return nil, errors.New("serial")
	}
	if opts.AdbAddr == "" {
		opts.AdbAddr = DefaultAdb()
	}
	if opts.MaxSize <= 0 {
		opts.MaxSize = 1920
	}
	if opts.MaxFPS <= 0 {
		opts.MaxFPS = 60
	}
	if opts.BitRate <= 0 {
		opts.BitRate = 8_000_000
	}
	serverBytes, err := os.ReadFile(opts.ServerPath)
	if err != nil || len(serverBytes) == 0 {
		return nil, errors.New("scrcpy-server missing")
	}

	if err := ensureRemoteFile(parent, opts.AdbAddr, opts.Serial, remoteScrcpyServerPath, serverBytes); err != nil {
		return nil, fmt.Errorf("push server: %w", err)
	}

	var rnd [4]byte
	if _, err := rand.Read(rnd[:]); err != nil {
		return nil, err
	}
	scid := binary.BigEndian.Uint32(rnd[:]) & 0x7fffffff
	scidHex := fmt.Sprintf("%08x", scid)

	ctx, cancel := context.WithCancel(parent)
	shellCmd := fmt.Sprintf(
		"CLASSPATH=%s /system/bin/app_process / com.genymobile.scrcpy.Server %s "+
			"scid=%s tunnel_forward=true send_dummy_byte=false send_device_meta=false "+
			"video_codec=h264 audio_codec=aac audio=true control=true clipboard_autosync=false "+
			"max_size=%d max_fps=%d video_codec_options=i-frame-interval=1 "+
			"video_bit_rate=%d audio_bit_rate=128000 cleanup=false power_on=true log_level=error",
		remoteScrcpyServerPath, scrcpyServerVersion, scidHex, opts.MaxSize, opts.MaxFPS, opts.BitRate,
	)

	shellConn, err := startTransportShell(ctx, opts.AdbAddr, opts.Serial, shellCmd)
	if err != nil {
		cancel()
		return nil, fmt.Errorf("start scrcpy-server: %w", err)
	}

	// Drain shell stdout/stderr so the adb shell stream never stalls.
	go func() {
		_, _ = io.Copy(io.Discard, shellConn)
	}()

	sockets, err := dialScrcpySockets(ctx, opts.AdbAddr, opts.Serial, "scrcpy_"+scidHex)
	if err != nil {
		_ = shellConn.Close()
		cancel()
		return nil, fmt.Errorf("connect scrcpy sockets: %w", err)
	}

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		for _, s := range sockets {
			_ = s.Close()
		}
		_ = shellConn.Close()
		cancel()
		return nil, err
	}

	bridge := &LocalScreenBridge{
		Addr:   ln.Addr().String(),
		cancel: cancel,
		done:   make(chan error, 1),
		ln:     ln,
	}

	go func() {
		defer close(bridge.done)
		defer cancel()
		defer ln.Close()
		defer shellConn.Close()
		defer func() {
			for _, s := range sockets {
				_ = s.Close()
			}
		}()

		client, acceptErr := acceptOneLoopback(ctx, ln, 15*time.Second)
		if acceptErr != nil {
			bridge.done <- acceptErr
			return
		}
		defer client.Close()

		// Closing connections wakes blocked reads on cancellation.
		go func() {
			<-ctx.Done()
			_ = client.Close()
			for _, s := range sockets {
				_ = s.Close()
			}
			_ = shellConn.Close()
		}()

		bridge.done <- pumpNativeSession(ctx, client, sockets[0], sockets[1], sockets[2])
	}()

	return bridge, nil
}

func acceptOneLoopback(ctx context.Context, ln net.Listener, timeout time.Duration) (net.Conn, error) {
	type res struct {
		c   net.Conn
		err error
	}
	ch := make(chan res, 1)
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				ch <- res{err: err}
				return
			}
			host, _, splitErr := net.SplitHostPort(c.RemoteAddr().String())
			if splitErr == nil && host == "127.0.0.1" {
				ch <- res{c: c}
				return
			}
			_ = c.Close()
		}
	}()
	timer := time.NewTimer(timeout)
	defer timer.Stop()
	select {
	case r := <-ch:
		return r.c, r.err
	case <-ctx.Done():
		_ = ln.Close()
		return nil, ctx.Err()
	case <-timer.C:
		_ = ln.Close()
		return nil, errors.New("client timeout")
	}
}

func pumpNativeSession(ctx context.Context, client net.Conn, video, audio, control io.ReadWriter) error {
	var writeMu sync.Mutex
	emit := func(packet []byte) error {
		writeMu.Lock()
		defer writeMu.Unlock()
		var head [4]byte
		binary.BigEndian.PutUint32(head[:], uint32(len(packet)))
		if _, err := client.Write(head[:]); err != nil {
			return err
		}
		_, err := client.Write(packet)
		return err
	}

	// Drain unsolicited device control events (e.g., clipboard acks).
	go func() {
		_, _ = io.Copy(io.Discard, control)
	}()

	errCh := make(chan error, 3)

	// Video downlink (required)
	go func() {
		errCh <- CopyScrcpy(video, 0, emit)
	}()

	// Audio downlink (optional: disabled audio emits marker and stays alive until ctx ends)
	go func() {
		err := CopyScrcpy(audio, 2, emit)
		if err == nil {
			<-ctx.Done()
			errCh <- ctx.Err()
			return
		}
		// Audio failure should not kill video if context is still live.
		<-ctx.Done()
		errCh <- ctx.Err()
	}()

	// Control uplink (length-prefixed client input -> validated scrcpy control messages)
	go func() {
		errCh <- pumpControlUplink(client, control)
	}()

	return <-errCh
}

func pumpControlUplink(client io.Reader, control io.Writer) error {
	var head [4]byte
	for {
		if _, err := io.ReadFull(client, head[:]); err != nil {
			if errors.Is(err, io.EOF) {
				return nil
			}
			return err
		}
		n := binary.BigEndian.Uint32(head[:])
		if n == 0 || n > maxControlPacket {
			return errors.New("invalid control frame")
		}
		body := make([]byte, n)
		if _, err := io.ReadFull(client, body); err != nil {
			return err
		}
		if !validLocalControl(body) {
			return errors.New("invalid control payload")
		}
		if _, err := control.Write(body); err != nil {
			return err
		}
	}
}

func validLocalControl(b []byte) bool {
	if len(b) == 0 {
		return false
	}
	switch b[0] {
	case 0: // INJECT_KEYCODE
		return len(b) == 14 && b[1] <= 1
	case 1: // INJECT_TEXT
		return len(b) >= 5 && len(b) <= maxControlPacket && int(binary.BigEndian.Uint32(b[1:5])) == len(b)-5
	case 2: // INJECT_TOUCH_EVENT
		return len(b) == 32 && (b[1] == 0 || b[1] == 1 || b[1] == 2)
	case 3: // INJECT_SCROLL_EVENT
		return len(b) == 21
	case 4: // BACK_OR_SCREEN_ON
		return len(b) == 2 && b[1] <= 1
	}
	return false
}

func dialTransport(ctx context.Context, addr, serial string) (net.Conn, error) {
	conn, err := dial(ctx, addr)
	if err != nil {
		return nil, err
	}
	if err := call(conn, "host:transport:"+serial); err != nil {
		_ = conn.Close()
		return nil, err
	}
	return conn, nil
}

func startTransportShell(ctx context.Context, addr, serial, command string) (net.Conn, error) {
	if !commandOK(command) {
		return nil, errors.New("shell")
	}
	conn, err := dialTransport(ctx, addr, serial)
	if err != nil {
		return nil, err
	}
	if err := call(conn, "shell,v2,raw:"+command); err != nil {
		_ = conn.Close()
		return nil, err
	}
	return conn, nil
}

func dialScrcpySockets(ctx context.Context, addr, serial, abstractName string) ([]net.Conn, error) {
	sockets := make([]net.Conn, 0, 3)
	deadline := time.Now().Add(8 * time.Second)
	for len(sockets) < 3 {
		conn, err := dialTransport(ctx, addr, serial)
		if err == nil {
			err = call(conn, "localabstract:"+abstractName)
			if err != nil {
				_ = conn.Close()
			}
		}
		if err == nil {
			sockets = append(sockets, conn)
			continue
		}
		if time.Now().After(deadline) {
			for _, s := range sockets {
				_ = s.Close()
			}
			return nil, err
		}
		select {
		case <-ctx.Done():
			for _, s := range sockets {
				_ = s.Close()
			}
			return nil, ctx.Err()
		case <-time.After(50 * time.Millisecond):
		}
	}
	return sockets, nil
}

func ensureRemoteFile(ctx context.Context, addr, serial, remotePath string, data []byte) error {
	conn, err := dialTransport(ctx, addr, serial)
	if err != nil {
		return err
	}
	defer conn.Close()
	if err := call(conn, "sync:"); err != nil {
		return err
	}

	// Fast-path STAT: skip push if file already exists with exact expected size.
	if err := writeSyncHeader(conn, "STAT", uint32(len(remotePath))); err == nil {
		if _, err := conn.Write([]byte(remotePath)); err == nil {
			var reply [16]byte
			if _, err := io.ReadFull(conn, reply[:]); err == nil && string(reply[:4]) == "STAT" {
				mode := binary.LittleEndian.Uint32(reply[4:8])
				size := binary.LittleEndian.Uint32(reply[8:12])
				if mode != 0 && int(size) == len(data) {
					return nil
				}
			}
		}
	}

	// Re-open sync cleanly for SEND in case STAT wasn't supported or mismatched.
	sendConn, err := dialTransport(ctx, addr, serial)
	if err != nil {
		return err
	}
	defer sendConn.Close()
	if err := call(sendConn, "sync:"); err != nil {
		return err
	}

	target := fmt.Sprintf("%s,%d", remotePath, 0o100644)
	if err := writeSyncHeader(sendConn, "SEND", uint32(len(target))); err != nil {
		return err
	}
	if _, err := sendConn.Write([]byte(target)); err != nil {
		return err
	}
	const chunkLimit = 64 * 1024
	for offset := 0; offset < len(data); offset += chunkLimit {
		end := offset + chunkLimit
		if end > len(data) {
			end = len(data)
		}
		chunk := data[offset:end]
		if err := writeSyncHeader(sendConn, "DATA", uint32(len(chunk))); err != nil {
			return err
		}
		if _, err := sendConn.Write(chunk); err != nil {
			return err
		}
	}
	if err := writeSyncHeader(sendConn, "DONE", uint32(time.Now().Unix())); err != nil {
		return err
	}
	var resp [8]byte
	if _, err := io.ReadFull(sendConn, resp[:]); err != nil {
		return err
	}
	status := string(resp[:4])
	msgLen := binary.LittleEndian.Uint32(resp[4:8])
	if msgLen > 0 && msgLen <= 4096 {
		msg := make([]byte, msgLen)
		_, _ = io.ReadFull(sendConn, msg)
	}
	if status != "OKAY" {
		return errors.New("sync send failed")
	}
	return nil
}

func writeSyncHeader(w io.Writer, id string, arg uint32) error {
	var head [8]byte
	copy(head[:4], id)
	binary.LittleEndian.PutUint32(head[4:8], arg)
	_, err := w.Write(head[:])
	return err
}

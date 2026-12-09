// Runs under the adb shell UID. Audio goes to the shell's raw stdout. Both the
// phone-owned consent pipe and the desktop heartbeat must stay open.
package main

import (
	"bufio"
	"bytes"
	"context"
	"crypto/rand"
	"encoding/binary"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"time"
)

const (
	authority  = "content://dev.phonestation.adbkeep.microphone"
	readyReply = "Result: Bundle[{phone_station_microphone=ready}]"
)

func main() {
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, syscall.SIGINT, syscall.SIGHUP)
	defer stop()
	if len(os.Args) != 3 || !validSession(os.Args[1]) {
		fmt.Fprintln(os.Stderr, "microphone: invalid session or mode")
		os.Exit(2)
	}
	source, ok := captureSource(os.Args[2])
	if !ok {
		fmt.Fprintln(os.Stderr, "microphone: unsupported capture mode")
		os.Exit(2)
	}
	if err := run(ctx, os.Args[1], source); err != nil {
		fmt.Fprintf(os.Stderr, "microphone: %v\n", err)
		os.Exit(1)
	}
}

func validSession(id string) bool {
	return len(id) == 32 && strings.Trim(id, "0123456789abcdef") == ""
}

// mic keeps the microphone as the platform presents it, including speaker
// bleed. voice asks for the call capture path so the device can insert its
// acoustic echo canceler and noise suppressor.
func captureSource(mode string) (string, bool) {
	switch mode {
	case "mic":
		return "mic", true
	case "voice":
		return "mic-voice-communication", true
	default:
		return "", false
	}
}

func run(parent context.Context, id, source string) error {
	// Linux Pdeathsig binds to the calling OS thread (TID). Lock this goroutine
	// so Go's scheduler cannot exit the spawning thread and kill child processes.
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()

	start := time.Now()
	ctx, cancel := context.WithCancel(parent)
	defer cancel()
	desktopReady := watchPulses(ctx, cancel, os.Stdin, 4*time.Second)

	lease := child(ctx, "/system/bin/content", "read", "--uri", authority+"/lease/"+id)
	pulses, err := lease.StdoutPipe()
	if err != nil {
		return err
	}
	if err := lease.Start(); err != nil {
		return err
	}
	defer releaseLease(id)
	defer stopChild(lease)
	phoneReady := watchPulses(ctx, cancel, pulses, 4*time.Second)
	for _, ready := range []<-chan struct{}{desktopReady, phoneReady} {
		select {
		case <-ready:
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	leaseElapsed := time.Since(start)

	var random [4]byte
	if _, err := rand.Read(random[:]); err != nil {
		return err
	}
	scid := fmt.Sprintf("%08x", binary.BigEndian.Uint32(random[:])&0x7fffffff)
	socketStart := time.Now()
	recorder := child(ctx, "/system/bin/app_process", "/", "com.genymobile.scrcpy.Server", "4.1", "scid="+scid,
		"video=false", "control=false", "audio=true", "audio_source="+source, "audio_codec=raw",
		"tunnel_forward=true", "send_dummy_byte=false", "send_device_meta=false",
		"send_stream_meta=true", "send_frame_meta=false", "power_on=false", "cleanup=false", "log_level=error")
	recorder.Env = append(os.Environ(), "CLASSPATH="+filepath.Join(filepath.Dir(os.Args[0]), "scrcpy-server.jar"))
	if err := recorder.Start(); err != nil {
		return err
	}
	defer stopChild(recorder)

	startup, endStartup := context.WithTimeout(ctx, 4*time.Second)
	defer endStartup()
	socket, err := openRecorder(startup, "\x00scrcpy_"+scid)
	if err != nil {
		return err
	}
	endStartup()
	socketElapsed := time.Since(socketStart)
	defer socket.Close()
	stopRead := context.AfterFunc(ctx, func() { _ = socket.Close() })
	defer stopRead()
	firstBlockStart := time.Now()
	return copyAudio(socket, os.Stdout, func() error {
		firstBlockElapsed := time.Since(firstBlockStart)
		readyStart := time.Now()
		err := confirmReady(ctx, func(cmdCtx context.Context) *exec.Cmd {
			return child(cmdCtx, "/system/bin/content", "call", "--uri", authority, "--method", "ready", "--arg", id)
		}, readyReply, 2*time.Second, 2*time.Second)
		if err != nil {
			return err
		}
		readyElapsed := time.Since(readyStart)
		fmt.Fprintf(os.Stderr, "timing lease_ms=%d socket_ms=%d first_block_ms=%d ready_ms=%d total_ms=%d\n",
			leaseElapsed.Milliseconds(),
			socketElapsed.Milliseconds(),
			firstBlockElapsed.Milliseconds(),
			readyElapsed.Milliseconds(),
			time.Since(start).Milliseconds())
		return nil
	})
}

// confirmReady starts a command on the caller's OS thread (preserving Linux
// Pdeathsig) and returns as soon as the first output line matches expected.
// The child exits naturally in the background and is killed only if it exceeds
// grace or if ctx is canceled.
func confirmReady(ctx context.Context, start func(context.Context) *exec.Cmd, expected string, timeout, grace time.Duration) error {
	cmdCtx, cmdCancel := context.WithCancel(ctx)
	pr, pw, err := os.Pipe()
	if err != nil {
		cmdCancel()
		return err
	}
	cmd := start(cmdCtx)
	cmd.Stdout = pw
	if err := cmd.Start(); err != nil {
		cmdCancel()
		_ = pr.Close()
		_ = pw.Close()
		return err
	}
	_ = pw.Close()

	type lineResult struct {
		line string
		err  error
	}
	ch := make(chan lineResult, 1)
	go func() {
		reader := bufio.NewReader(io.LimitReader(pr, 64*1024))
		line, err := reader.ReadString('\n')
		ch <- lineResult{line: line, err: err}
	}()

	timer := time.NewTimer(timeout)
	defer timer.Stop()

	select {
	case res := <-ch:
		if (res.err == nil || res.err == io.EOF) && strings.TrimSpace(res.line) == expected {
			go func() {
				defer cmdCancel()
				if grace > 0 {
					_ = pr.SetReadDeadline(time.Now().Add(grace))
					killTimer := time.AfterFunc(grace, cmdCancel)
					defer killTimer.Stop()
				}
				if _, err := io.Copy(io.Discard, pr); err != nil {
					cmdCancel()
				}
				_ = pr.Close()
				_ = cmd.Wait()
			}()
			return nil
		}
		cmdCancel()
		_ = pr.Close()
		stopChild(cmd)
		return fmt.Errorf("phone denied microphone lease")
	case <-timer.C:
		cmdCancel()
		_ = pr.Close()
		stopChild(cmd)
		<-ch
		return fmt.Errorf("phone denied microphone lease")
	case <-ctx.Done():
		cmdCancel()
		_ = pr.Close()
		stopChild(cmd)
		<-ch
		return ctx.Err()
	}
}

func releaseLease(id string) {
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	_ = exec.CommandContext(ctx, "/system/bin/content", "call", "--uri", authority, "--method", "release", "--arg", id).Run()
}

func child(ctx context.Context, path string, args ...string) *exec.Cmd {
	cmd := exec.CommandContext(ctx, path, args...)
	bindToParent(cmd)
	return cmd
}

func stopChild(cmd *exec.Cmd) {
	if cmd.Process != nil {
		_ = cmd.Process.Kill()
	}
	_ = cmd.Wait()
}

func watchPulses(ctx context.Context, cancel context.CancelFunc, reader io.Reader, timeout time.Duration) <-chan struct{} {
	ready := make(chan struct{})
	pulses := make(chan struct{}, 1)
	go func() {
		var pulse [1]byte
		for {
			if _, err := io.ReadFull(reader, pulse[:]); err != nil || pulse[0] != 1 {
				cancel()
				return
			}
			select {
			case pulses <- struct{}{}:
			case <-ctx.Done():
				return
			}
		}
	}()
	go func() {
		first := true
		for {
			timer := time.NewTimer(timeout)
			select {
			case <-ctx.Done():
				timer.Stop()
				return
			case <-timer.C:
				cancel()
				return
			case <-pulses:
				timer.Stop()
				if first {
					close(ready)
					first = false
				}
			}
		}
	}()
	return ready
}

func openRecorder(ctx context.Context, name string) (net.Conn, error) {
	dialer := net.Dialer{}
	for {
		socket, err := dialer.DialContext(ctx, "unix", name)
		if err == nil {
			return socket, nil
		}
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-time.After(15 * time.Millisecond):
		}
	}
}

func copyAudio(source net.Conn, dest io.Writer, ready func() error) error {
	var header [4]byte
	// 48 kHz stereo PCM16 LE, packed in 10 ms blocks across adb.
	var block [480 * 4]byte
	if err := source.SetReadDeadline(time.Now().Add(3 * time.Second)); err != nil {
		return err
	}
	if _, err := io.ReadFull(source, header[:]); err != nil {
		return err
	}
	if !bytes.Equal(header[:], []byte{0, 'r', 'a', 'w'}) {
		return fmt.Errorf("scrcpy microphone unavailable")
	}
	if _, err := io.ReadFull(source, block[:]); err != nil {
		return err
	}
	if err := ready(); err != nil {
		return err
	}
	if _, err := dest.Write([]byte("PSM1")); err != nil {
		return err
	}
	for {
		if _, err := dest.Write(block[:]); err != nil {
			return err
		}
		if err := source.SetReadDeadline(time.Now().Add(2 * time.Second)); err != nil {
			return err
		}
		if _, err := io.ReadFull(source, block[:]); err != nil {
			return err
		}
	}
}

package main

import (
	"bytes"
	"context"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"
)

func TestCaptureSource(t *testing.T) {
	source, ok := captureSource("mic")
	if !ok || source != "mic" {
		t.Fatalf("mic source = %q, ok = %v", source, ok)
	}
	source, ok = captureSource("voice")
	if !ok || source != "mic-voice-communication" {
		t.Fatalf("voice source = %q, ok = %v", source, ok)
	}
	for _, mode := range []string{"", "output", "playback", "mic-voice-communication", "MIC", "voice "} {
		if _, ok := captureSource(mode); ok {
			t.Fatalf("accepted %q", mode)
		}
	}
	if validSession("0123456789abcdef0123456789abcdef") != true || validSession("0123456789ABCDEF0123456789abcdef") || validSession("short") {
		t.Fatal("session check drifted")
	}
}

func TestAudioHeaderAndPayload(t *testing.T) {
	for _, test := range []struct {
		name   string
		header []byte
		valid  bool
	}{
		{"raw", []byte{0, 'r', 'a', 'w'}, true},
		{"disabled", []byte{0, 0, 0, 0}, false},
		{"different codec", []byte("opus"), false},
	} {
		t.Run(test.name, func(t *testing.T) {
			read, write := net.Pipe()
			defer read.Close()
			pcm := bytes.Repeat([]byte{0x01, 0x83, 0x9a, 0x24}, 480)
			go func() {
				defer write.Close()
				_, _ = write.Write(test.header)
				_, _ = write.Write(pcm[:3])
				_, _ = write.Write(pcm[3:])
			}()
			var dest bytes.Buffer
			ready := false
			_ = copyAudio(read, &dest, func() error {
				ready = true
				if dest.Len() != 0 {
					t.Fatal("sent audio before confirming the phone's lease")
				}
				return nil
			})
			if ready != test.valid {
				t.Fatalf("ready = %v, want %v", ready, test.valid)
			}
			if test.valid && !bytes.Equal(dest.Bytes(), append([]byte("PSM1"), pcm...)) {
				t.Fatal("raw PCM changed in transit")
			}
			if !test.valid && dest.Len() != 0 {
				t.Fatal("invalid stream produced output")
			}
		})
	}
	t.Run("denied ready emits no audio", func(t *testing.T) {
		read, write := net.Pipe()
		defer read.Close()
		pcm := bytes.Repeat([]byte{0x10, 0x20, 0x30, 0x40}, 480)
		go func() {
			defer write.Close()
			_, _ = write.Write([]byte{0, 'r', 'a', 'w'})
			_, _ = write.Write(pcm)
		}()
		var dest bytes.Buffer
		err := copyAudio(read, &dest, func() error { return context.DeadlineExceeded })
		if err == nil || dest.Len() != 0 {
			t.Fatalf("expected error with zero output, err=%v len=%d", err, dest.Len())
		}
	})
}

func TestPulseLeaseEndsOnDisconnectOrSilence(t *testing.T) {
	for _, disconnect := range []bool{false, true} {
		ctx, cancel := context.WithCancel(context.Background())
		read, write := net.Pipe()
		ready := watchPulses(ctx, cancel, read, 100*time.Millisecond)
		if _, err := write.Write([]byte{1}); err != nil {
			t.Fatal(err)
		}
		select {
		case <-ready:
		case <-time.After(time.Second):
			t.Fatal("did not acknowledge the lease")
		}
		if disconnect {
			_ = write.Close()
		}
		select {
		case <-ctx.Done():
		case <-time.After(time.Second):
			t.Fatal("ended lease kept capture alive")
		}
		cancel()
		_ = read.Close()
		_ = write.Close()
	}
}

func TestConfirmReadyReturnsBeforeProcessExit(t *testing.T) {
	start := time.Now()
	err := confirmReady(context.Background(), func(ctx context.Context) *exec.Cmd {
		return exec.CommandContext(ctx, "/bin/sh", "-c", "printf '%s\\n' '"+readyReply+"'; sleep 1.2")
	}, readyReply, 2*time.Second, 2*time.Second)
	if err != nil {
		t.Fatalf("confirmReady failed: %v", err)
	}
	if elapsed := time.Since(start); elapsed > 600*time.Millisecond {
		t.Fatalf("confirmReady waited %v for slow process exit", elapsed)
	}
}

func TestConfirmReadyKillsHungChildAfterGrace(t *testing.T) {
	pidFile := filepath.Join(t.TempDir(), "pid")
	err := confirmReady(context.Background(), func(ctx context.Context) *exec.Cmd {
		return exec.CommandContext(ctx, "/bin/sh", "-c",
			`echo $$ > "$1"; printf '%s\n' "$2"; exec sleep 20`,
			"hung", pidFile, readyReply)
	}, readyReply, 2*time.Second, 150*time.Millisecond)
	if err != nil {
		t.Fatalf("confirmReady failed: %v", err)
	}
	raw, err := os.ReadFile(pidFile)
	if err != nil {
		t.Fatalf("read pid file: %v", err)
	}
	pid, err := strconv.Atoi(strings.TrimSpace(string(raw)))
	if err != nil {
		t.Fatalf("parse pid: %v", err)
	}
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if err := syscall.Kill(pid, 0); err != nil {
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
	_ = syscall.Kill(pid, syscall.SIGKILL)
	t.Fatalf("hung child pid %d survived grace deadline", pid)
}

func TestConfirmReadyRejectsDeniedOrTimeout(t *testing.T) {
	t.Run("denied status", func(t *testing.T) {
		err := confirmReady(context.Background(), func(ctx context.Context) *exec.Cmd {
			return exec.CommandContext(ctx, "/bin/sh", "-c", "printf 'Result: Bundle[{phone_station_microphone=busy}]\\n'")
		}, readyReply, time.Second, time.Second)
		if err == nil {
			t.Fatal("expected error for busy reply")
		}
	})
	t.Run("timeout", func(t *testing.T) {
		start := time.Now()
		err := confirmReady(context.Background(), func(ctx context.Context) *exec.Cmd {
			return exec.CommandContext(ctx, "/bin/sh", "-c", "exec sleep 10")
		}, readyReply, 150*time.Millisecond, time.Second)
		if err == nil {
			t.Fatal("expected timeout error")
		}
		if elapsed := time.Since(start); elapsed > time.Second {
			t.Fatalf("timeout took too long: %v", elapsed)
		}
	})
	t.Run("canceled context", func(t *testing.T) {
		ctx, cancel := context.WithCancel(context.Background())
		time.AfterFunc(80*time.Millisecond, cancel)
		err := confirmReady(ctx, func(cmdCtx context.Context) *exec.Cmd {
			return exec.CommandContext(cmdCtx, "/bin/sh", "-c", "exec sleep 10")
		}, readyReply, 2*time.Second, time.Second)
		if err == nil {
			t.Fatal("expected cancel error")
		}
	})
}

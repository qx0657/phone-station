package main

import (
	"bytes"
	"context"
	"errors"
	"reflect"
	"sync"
	"sync/atomic"
	"testing"
	"time"
	"unsafe"

	"phone-station/link"
)

func TestLinkGateZeroValue(t *testing.T) {
	var g gateway
	lease, err := g.link.Acquire(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := g.link.TryAcquire(); ok {
		t.Fatal("zero value allowed two holders")
	}
	lease.Release()
	lease.Release()
	again, ok := g.link.TryAcquire()
	if !ok {
		t.Fatal("release stuck the zero value gate")
	}
	again.Release()
}

func TestLinkGateCallPhaseBeforeSend(t *testing.T) {
	outcome := outcomeBeforeSend(context.DeadlineExceeded)
	if outcome.Phase != BeforeSend || outcome.State != "" || outcome.Body != nil || outcome.Err != context.DeadlineExceeded {
		t.Fatal(outcome)
	}
	if AfterDispatch <= BeforeSend || ReplyReceived <= AfterDispatch {
		t.Fatal("phase order")
	}
}

func TestLinkGateDeadlineReturnsBeforeRelease(t *testing.T) {
	g := &gateway{}
	var sends atomic.Int32
	g.linkCall = func(context.Context, string, string, []byte) (string, []byte, error) {
		sends.Add(1)
		return "complete", []byte("{}"), nil
	}
	entered := make(chan struct{})
	release := make(chan struct{})
	go func() {
		lease, err := g.link.Acquire(context.Background())
		if err != nil {
			t.Errorf("hold: %v", err)
		}
		close(entered)
		<-release
		if lease != nil {
			lease.Release()
		}
	}()
	select {
	case <-entered:
	case <-time.After(time.Second):
		t.Fatal("holder did not take the lease")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Millisecond)
	defer cancel()
	done := make(chan error, 1)
	go func() {
		_, _, err := g.callLink(ctx, "0123456789abcdef0123456789abcdef", "meta.ping", []byte("{}"))
		done <- err
	}()
	select {
	case err := <-done:
		if err != context.DeadlineExceeded {
			t.Fatal(err)
		}
	case <-time.After(time.Second):
		t.Fatal("deadline waited for the holder")
	}
	if sends.Load() != 0 {
		t.Fatal("expired control reached the session")
	}
	close(release)
	ctx, cancel = context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	state, _, err := g.callLink(ctx, "0123456789abcdef0123456789abcdef", "meta.ping", []byte("{}"))
	if err != nil || state != "complete" || sends.Load() != 1 {
		t.Fatal(state, err, sends.Load())
	}
}

func TestLinkGateUploadDeadlineDoesNotOpenSession(t *testing.T) {
	g := &gateway{}
	lease, ok := g.link.TryAcquire()
	if !ok {
		t.Fatal("lease")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Millisecond)
	defer cancel()
	done := make(chan error, 1)
	go func() {
		done <- g.putLinkReader(ctx, "wide.bin", bytes.NewReader([]byte("x")), 1)
	}()
	select {
	case err := <-done:
		if err != context.DeadlineExceeded {
			t.Fatal(err)
		}
	case <-time.After(time.Second):
		t.Fatal("upload wait hung")
	}
	lease.Release()
}

func TestLinkGateQueueFull(t *testing.T) {
	g := &gateway{}
	lease, ok := g.link.TryAcquire()
	if !ok {
		t.Fatal("lease")
	}
	defer lease.Release()
	cancels := make([]context.CancelFunc, linkQueueLimit)
	finished := make(chan error, linkQueueLimit)
	for i := 0; i < linkQueueLimit; i++ {
		ctx, cancel := context.WithCancel(context.Background())
		cancels[i] = cancel
		go func(ctx context.Context) {
			_, err := g.link.Acquire(ctx)
			finished <- err
		}(ctx)
	}
	deadline := time.Now().Add(time.Second)
	for g.link.waiting() != linkQueueLimit && time.Now().Before(deadline) {
		time.Sleep(time.Millisecond)
	}
	if g.link.waiting() != linkQueueLimit {
		t.Fatal("queue did not fill", g.link.waiting())
	}
	_, err := g.link.Acquire(context.Background())
	if !errors.Is(err, errLinkQueueFull) {
		t.Fatal(err)
	}
	for _, cancel := range cancels {
		cancel()
	}
	for i := 0; i < linkQueueLimit; i++ {
		select {
		case err := <-finished:
			if err != context.Canceled {
				t.Fatal(err)
			}
		case <-time.After(time.Second):
			t.Fatal("queued waiter stayed after cancel")
		}
	}
}

func TestLinkGateCancelAndReleaseTogether(t *testing.T) {
	g := &gateway{}
	var sends atomic.Int32
	g.linkCall = func(context.Context, string, string, []byte) (string, []byte, error) {
		sends.Add(1)
		return "complete", []byte("{}"), nil
	}
	for i := 0; i < 40; i++ {
		lease, ok := g.link.TryAcquire()
		if !ok {
			t.Fatal("gate stuck before iteration", i)
		}
		ctx, cancel := context.WithCancel(context.Background())
		finished := make(chan error, 1)
		go func() {
			_, _, err := g.callLink(ctx, "0123456789abcdef0123456789abcdef", "device.status", []byte("{}"))
			finished <- err
		}()
		deadline := time.Now().Add(time.Second)
		for g.link.waiting() != 1 && time.Now().Before(deadline) {
			time.Sleep(time.Millisecond)
		}
		if g.link.waiting() != 1 {
			t.Fatal("not queued", i)
		}
		before := sends.Load()
		var group sync.WaitGroup
		group.Add(2)
		go func() { defer group.Done(); cancel() }()
		go func() { defer group.Done(); lease.Release() }()
		group.Wait()
		select {
		case err := <-finished:
			after := sends.Load()
			if err != nil {
				if !errors.Is(err, context.Canceled) || after != before {
					t.Fatal(err, before, after)
				}
			} else if after != before+1 {
				t.Fatal("success without send", before, after)
			}
		case <-time.After(time.Second):
			t.Fatal("cancel and release hung", i)
		}
		if next, ok := g.link.TryAcquire(); !ok {
			t.Fatal("gate stuck after iteration", i)
		} else {
			next.Release()
		}
	}
}

func TestLinkGateHeartbeatSkipsWhileBusy(t *testing.T) {
	g := &gateway{linkLocal: true}
	lease, ok := g.link.TryAcquire()
	if !ok {
		t.Fatal("lease")
	}
	defer lease.Release()
	var sends atomic.Int32
	g.linkCall = func(context.Context, string, string, []byte) (string, []byte, error) {
		sends.Add(1)
		return "complete", []byte("{}"), nil
	}
	result := g.probeLocal("token")
	if !result.skipped || result.ok || sends.Load() != 0 {
		t.Fatal(result, sends.Load())
	}
}

func TestLinkGateEventWaitDoesNotHoldLease(t *testing.T) {
	g := &gateway{eventsReady: true, live: newLiveEvents()}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Millisecond)
	defer cancel()
	_, _, err := g.callLink(ctx, "0123456789abcdef0123456789abcdef", "event.wait", []byte(`{"clipboard":0,"notifications":0}`))
	if err != context.DeadlineExceeded {
		t.Fatal(err)
	}
	lease, ok := g.link.TryAcquire()
	if !ok {
		t.Fatal("event.wait held the gate")
	}
	lease.Release()
	if _, _, err := g.callLink(context.Background(), "0123456789abcdef0123456789abcdef", "event.states", nil); err != nil {
		t.Fatal(err)
	}
	lease, ok = g.link.TryAcquire()
	if !ok {
		t.Fatal("event.states held the gate")
	}
	lease.Release()
}

func TestLinkGateOldSessionLateClose(t *testing.T) {
	g := &gateway{}
	oldSession := &link.LocalSession{}
	current := &link.LocalSession{}
	markSessionEnded(t, oldSession)
	markSessionEnded(t, current)
	g.linkSession = current
	g.eventsReady = true
	lease, ok := g.link.TryAcquire()
	if !ok {
		t.Fatal("lease")
	}
	finished := make(chan struct{})
	go func() {
		g.readLinkEvents(oldSession)
		close(finished)
	}()
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Millisecond)
	defer cancel()
	_, _, err := g.callLink(ctx, "0123456789abcdef0123456789abcdef", "meta.ping", []byte("{}"))
	if err != context.DeadlineExceeded {
		t.Fatal(err)
	}
	select {
	case <-finished:
		t.Fatal("old close ran before the lease was released")
	default:
	}
	lease.Release()
	select {
	case <-finished:
	case <-time.After(time.Second):
		t.Fatal("old close did not finish")
	}
	if !g.eventsReady {
		t.Fatal("old session cleared the replacement")
	}
	g.readLinkEvents(current)
	if g.eventsReady {
		t.Fatal("current session stayed ready after it ended")
	}
}

func markSessionEnded(t *testing.T, session *link.LocalSession) {
	t.Helper()
	field := reflect.ValueOf(session).Elem().FieldByName("ended")
	if !field.IsValid() {
		t.Fatal("ended field missing")
	}
	reflect.NewAt(field.Type(), unsafe.Pointer(field.UnsafeAddr())).Elem().SetBool(true)
}

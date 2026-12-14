package main

import (
	"context"
	"errors"
	"sync"
)

// LinkLease is one hold of the local link. Release is idempotent.
type LinkLease interface {
	Release()
}

// LinkGate is the single owner of the local link session.
// A zero value is ready. Acquire fails before it would wait on an expired context.
type LinkGate interface {
	Acquire(context.Context) (LinkLease, error)
	TryAcquire() (LinkLease, bool)
}

// CallPhase records whether a link call was allowed to touch the session.
type CallPhase uint8

const (
	BeforeSend CallPhase = iota
	AfterDispatch
	ReplyReceived
)

// CallOutcome is the gate's view of one link attempt.
type CallOutcome struct {
	Phase CallPhase
	State string
	Body  []byte
	Err   error
}

// errLinkQueueFull is returned when a request would become the 65th waiter.
// The operation has not touched the session.
var errLinkQueueFull = errors.New("远程请求队列已满，尚未执行")

const linkQueueLimit = 64

type linkWaiter struct {
	ready chan struct{}
	ctx   context.Context
}

type linkGate struct {
	mu      sync.Mutex
	busy    bool
	pending []*linkWaiter
}

type linkLease struct {
	gate *linkGate
	once sync.Once
}

var _ LinkGate = (*linkGate)(nil)

func (lease *linkLease) Release() {
	if lease == nil {
		return
	}
	lease.once.Do(func() {
		lease.gate.mu.Lock()
		lease.gate.releaseLocked()
		lease.gate.mu.Unlock()
	})
}

// Acquire waits for the single owner unless ctx ends first.
// A full waiter list returns errLinkQueueFull without queueing.
func (gate *linkGate) Acquire(ctx context.Context) (LinkLease, error) {
	return gate.acquire(ctx, true)
}

// acquireWait is for session maintenance that used to block on the mutex.
// It still returns when ctx ends, and it does not consume a request slot.
func (gate *linkGate) acquireWait(ctx context.Context) (LinkLease, error) {
	return gate.acquire(ctx, false)
}

func (gate *linkGate) acquire(ctx context.Context, limit bool) (LinkLease, error) {
	gate.mu.Lock()
	if err := ctx.Err(); err != nil {
		gate.mu.Unlock()
		return nil, err
	}
	if !gate.busy {
		gate.busy = true
		gate.mu.Unlock()
		return newLinkLease(gate), nil
	}
	if limit && len(gate.pending) >= linkQueueLimit {
		gate.mu.Unlock()
		return nil, errLinkQueueFull
	}
	waiter := &linkWaiter{ready: make(chan struct{}), ctx: ctx}
	gate.pending = append(gate.pending, waiter)
	gate.mu.Unlock()
	select {
	case <-waiter.ready:
		if err := ctx.Err(); err != nil {
			gate.abandonGrant()
			return nil, err
		}
		return newLinkLease(gate), nil
	case <-ctx.Done():
		gate.mu.Lock()
		queued := gate.drop(waiter)
		if !queued {
			// The grant won the race. Give the slot onward and do not send.
			gate.releaseLocked()
		}
		gate.mu.Unlock()
		return nil, ctx.Err()
	}
}

// TryAcquire is the health-probe path. It never queues.
func (gate *linkGate) TryAcquire() (LinkLease, bool) {
	gate.mu.Lock()
	defer gate.mu.Unlock()
	if gate.busy {
		return nil, false
	}
	gate.busy = true
	return newLinkLease(gate), true
}

func (gate *linkGate) waiting() int {
	gate.mu.Lock()
	defer gate.mu.Unlock()
	return len(gate.pending)
}

func newLinkLease(gate *linkGate) *linkLease {
	return &linkLease{gate: gate}
}

func (gate *linkGate) drop(waiter *linkWaiter) bool {
	for i, pending := range gate.pending {
		if pending == waiter {
			gate.pending = append(gate.pending[:i], gate.pending[i+1:]...)
			return true
		}
	}
	return false
}

func (gate *linkGate) abandonGrant() {
	gate.mu.Lock()
	gate.releaseLocked()
	gate.mu.Unlock()
}

func (gate *linkGate) releaseLocked() {
	if len(gate.pending) == 0 {
		gate.busy = false
		return
	}
	waiter := gate.pending[0]
	gate.pending = gate.pending[1:]
	close(waiter.ready)
}

func outcomeBeforeSend(err error) CallOutcome {
	return CallOutcome{Phase: BeforeSend, Err: err}
}

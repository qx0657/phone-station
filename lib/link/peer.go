package link

import (
	"net"
	"strconv"
	"sync"
	"syscall"
)

// Outbound is one private address with a kernel-assigned port.
// The socket is bound only to learn that port. Close releases it. Nothing calls Listen.
type Outbound struct {
	Address string
	close   func()
}

// Close releases the bound socket. A second call does nothing.
func (o Outbound) Close() {
	if o.close != nil {
		o.close()
	}
}

// PeerCandidate names a private IPv4 port this process can dial from.
// It does not listen, and the socket is not left accepting connections.
func PeerCandidate() (Outbound, error) {
	ip := firstPrivateV4()
	if ip == nil {
		return Outbound{}, errPeer
	}
	fd, err := syscall.Socket(syscall.AF_INET, syscall.SOCK_STREAM, 0)
	if err != nil {
		return Outbound{}, err
	}
	var once sync.Once
	closeFd := func() { once.Do(func() { _ = syscall.Close(fd) }) }
	syscall.CloseOnExec(fd)
	var raw [4]byte
	copy(raw[:], ip)
	if err = syscall.Bind(fd, &syscall.SockaddrInet4{Port: 0, Addr: raw}); err != nil {
		closeFd()
		return Outbound{}, err
	}
	sa, err := syscall.Getsockname(fd)
	if err != nil {
		closeFd()
		return Outbound{}, err
	}
	bound, ok := sa.(*syscall.SockaddrInet4)
	if !ok || bound.Port <= 0 {
		closeFd()
		return Outbound{}, errPeer
	}
	return Outbound{Address: net.JoinHostPort(ip.String(), strconv.Itoa(bound.Port)), close: closeFd}, nil
}

func firstPrivateV4() net.IP {
	for _, ip := range PrivateIPs() {
		if v4 := ip.To4(); v4 != nil {
			return v4
		}
	}
	return nil
}

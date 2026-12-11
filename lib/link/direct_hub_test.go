package link

import (
	"errors"
	"net"
	"strconv"
	"testing"
)

func TestPrivateIPsStayPrivate(t *testing.T) {
	for _, ip := range PrivateIPs() {
		if !PrivateUnicast(ip) || ip.IsLoopback() {
			t.Fatal(ip)
		}
	}
}

func TestDirectHubSharesOnePort(t *testing.T) {
	hub := NewDirectHub(nil)
	var ports []int
	hub.listen = func(ip net.IP, port int, self Identity, allow []PeerKey) (DirectAccept, error) {
		if !PrivateUnicast(ip) {
			t.Fatal(ip)
		}
		if port == 0 {
			port = 43111
		}
		ports = append(ports, port)
		return &fakeDirect{addr: net.JoinHostPort(ip.String(), strconv.Itoa(port)), closed: make(chan struct{})}, nil
	}
	self := mustIdentity(t)
	port, err := hub.Start([]net.IP{net.ParseIP("10.1.2.3"), net.ParseIP("8.8.8.8"), net.ParseIP("192.168.1.9")}, self, nil)
	if err != nil || port != 43111 || len(ports) != 2 || ports[0] != 43111 || ports[1] != 43111 {
		t.Fatalf("port %d %v %v", port, ports, err)
	}
	hub.Stop()
}

func TestDirectHubRefusesPublicOnly(t *testing.T) {
	hub := NewDirectHub(nil)
	hub.listen = func(net.IP, int, Identity, []PeerKey) (DirectAccept, error) {
		t.Fatal("listen")
		return nil, errors.New("bind")
	}
	if _, err := hub.Start([]net.IP{net.ParseIP("8.8.8.8"), net.ParseIP("127.0.0.1")}, mustIdentity(t), nil); err == nil || err.Error() != "bind" {
		t.Fatal(err)
	}
}

type fakeDirect struct {
	addr   string
	closed chan struct{}
}

func (f *fakeDirect) Accept() (*LocalSession, error) {
	<-f.closed
	return nil, errors.New("closed")
}

func (f *fakeDirect) Close() error {
	select {
	case <-f.closed:
	default:
		close(f.closed)
	}
	return nil
}

func (f *fakeDirect) Addr() string { return f.addr }

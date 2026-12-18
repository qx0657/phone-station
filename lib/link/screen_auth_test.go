package link

import (
	"bytes"
	"strings"
	"testing"
)

func TestScreenAuthMessageBytes(t *testing.T) {
	id := bytes.Repeat([]byte{0x11}, 16)
	session := strings.Repeat("a", 32)
	message, err := ScreenAuthMessage("phone", session, id)
	if err != nil {
		t.Fatal(err)
	}
	want := append([]byte("phone-station screen-v1phone"+session), id...)
	if !bytes.Equal(message, want) {
		t.Fatalf("%x", message)
	}
	if _, err = ScreenAuthMessage("desktop", session, id); err != nil {
		t.Fatal(err)
	}
	if _, err = ScreenAuthMessage("mac", session, id); err == nil {
		t.Fatal("role")
	}
	if _, err = ScreenAuthMessage("phone", strings.Repeat("A", 32), id); err == nil {
		t.Fatal("uppercase session")
	}
}

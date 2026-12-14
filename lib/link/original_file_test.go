package link

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"os"
	"path/filepath"
	"syscall"
	"testing"
)

func TestShareFileLengths(t *testing.T) {
	for _, size := range []int{0, 1, 8 << 20, (8 << 20) + 1} {
		payload := bytes.Repeat([]byte{0x5a}, size)
		if size > 0 {
			payload[0] = 0x01
			payload[len(payload)-1] = 0x02
		}
		file := roundTripShare(t, payload)
		if file.Size() != int64(size) {
			t.Fatalf("size %d got %d", size, file.Size())
		}
		got, err := io.ReadAll(file)
		if err != nil || !bytes.Equal(got, payload) {
			t.Fatalf("len %d read %v got %d", size, err, len(got))
		}
		path := stagedPath(t, file)
		if err := file.Close(); err != nil {
			t.Fatal(err)
		}
		if err := file.Close(); err != nil {
			t.Fatal(err)
		}
		if _, err := os.Stat(path); !os.IsNotExist(err) {
			t.Fatalf("close leaked %s %v", path, err)
		}
	}
}

func TestShareLimitUsesCounterAndSparseFile(t *testing.T) {
	var got int64
	const frame = int64(MainPayload)
	for got < MaxShareBytes {
		n := frame
		if MaxShareBytes-got < n {
			n = MaxShareBytes - got
		}
		if err := admitShare(MaxShareBytes, got, n); err != nil {
			t.Fatal(err)
		}
		got += n
	}
	if got != MaxShareBytes {
		t.Fatalf("counted %d", got)
	}
	if err := admitShare(MaxShareBytes, got, 1); err == nil {
		t.Fatal("one past the cap was accepted")
	}
	if err := admitShare(MaxShareBytes+1, 0, 0); err != ErrFileLimit {
		t.Fatal(err)
	}
	sparse, err := os.CreateTemp(t.TempDir(), "sparse-")
	if err != nil {
		t.Fatal(err)
	}
	defer sparse.Close()
	if err := sparse.Truncate(MaxShareBytes); err != nil {
		t.Fatal(err)
	}
	info, err := sparse.Stat()
	if err != nil || info.Size() != MaxShareBytes {
		t.Fatal(info, err)
	}
	var st syscall.Stat_t
	if err := syscall.Fstat(int(sparse.Fd()), &st); err != nil {
		t.Fatal(err)
	}
	if st.Blocks > 8 {
		t.Fatalf("sparse file allocated %d blocks", st.Blocks)
	}
}

func TestShareOverLimitAndBrokenFrames(t *testing.T) {
	dir := t.TempDir()
	prev := shareTempDir
	shareTempDir = func() string { return dir }
	defer func() { shareTempDir = prev }()

	over := shareStream(t, Frame{Kind: KindMessage, Payload: []byte(`{"type":"share","name":"pull.bin","size":2147483648,"channel":7}`)})
	if _, err := ReadShareFile(over); !errors.Is(err, ErrFileLimit) {
		t.Fatal(err)
	}
	if leftover(t, dir) {
		t.Fatal("over-limit created a file")
	}

	short := shareStream(t,
		Frame{Kind: KindMessage, Payload: []byte(`{"type":"share","name":"pull.bin","size":4,"channel":7}`)},
		Frame{Kind: KindData, Flags: FlagEnd, Channel: 7, Payload: []byte{1, 2}},
	)
	if _, err := ReadShareFile(short); !errors.Is(err, ErrFileIncomplete) {
		t.Fatal(err)
	}
	if leftover(t, dir) {
		t.Fatal("short end frame left a file")
	}

	truncated := shareStream(t, Frame{Kind: KindMessage, Payload: []byte(`{"type":"share","name":"pull.bin","size":4,"channel":7}`)})
	var cut [4]byte
	binary.BigEndian.PutUint32(cut[:], HeaderSize)
	if _, err := ReadShareFile(io.MultiReader(truncated, bytes.NewReader(append(cut[:], []byte{1, 2, 3, 4}...)))); !errors.Is(err, ErrFileIncomplete) {
		t.Fatal(err)
	}
	if leftover(t, dir) {
		t.Fatal("truncated frame left a file")
	}

	badEnd := shareStream(t,
		Frame{Kind: KindMessage, Payload: []byte(`{"type":"share","name":"pull.bin","size":1,"channel":7}`)},
		Frame{Kind: KindData, Flags: FlagEnd, Channel: 1, Payload: []byte{9}},
	)
	if _, err := ReadShareFile(badEnd); err == nil {
		t.Fatal("bad end frame")
	}
	if leftover(t, dir) {
		t.Fatal("bad end frame left a file")
	}

	payload := []byte{7}
	again := roundTripShare(t, payload)
	got, err := io.ReadAll(again)
	if err != nil || !bytes.Equal(got, payload) {
		t.Fatal(err, got)
	}
	_ = again.Close()
}

func TestShareDiskAndSeekFailuresRemoveTheFile(t *testing.T) {
	dir := t.TempDir()
	prevDir := shareTempDir
	prevWrite := shareWrite
	prevSeek := shareSeek
	shareTempDir = func() string { return dir }
	defer func() {
		shareTempDir = prevDir
		shareWrite = prevWrite
		shareSeek = prevSeek
	}()
	shareWrite = func(io.Writer, []byte) error { return syscall.ENOSPC }
	if _, err := ReadShareFile(streamOf(t, []byte{1, 2, 3})); !errors.Is(err, ErrFileSpace) {
		t.Fatal(err)
	}
	if leftover(t, dir) {
		t.Fatal("disk full left a file")
	}
	shareWrite = prevWrite
	shareSeek = func(*os.File) error { return io.ErrUnexpectedEOF }
	if _, err := ReadShareFile(streamOf(t, []byte{1, 2, 3})); err == nil {
		t.Fatal("seek")
	}
	if leftover(t, dir) {
		t.Fatal("seek failure left a file")
	}
}

func TestFetchFileStopsOrFallsThrough(t *testing.T) {
	ctx := context.Background()
	path := "/storage/emulated/0/DCIM/a.jpg"
	var peer int
	file, route, err := FetchFile(ctx, path, FilePlan{
		Direct: func(context.Context, string) (OriginalFile, error) {
			return memOriginal([]byte("direct")), nil
		},
		Peer: func(context.Context, string) (OriginalFile, error) {
			peer++
			return memOriginal([]byte("peer")), nil
		},
	})
	if err != nil || route != FileDirect || file.Size() != 6 || peer != 0 {
		t.Fatalf("direct %s %v peer %d", route, err, peer)
	}
	_ = file.Close()

	var relay int
	file, route, err = FetchFile(ctx, path, FilePlan{
		Direct: func(context.Context, string) (OriginalFile, error) {
			return memOriginal([]byte("partial")), errPeer
		},
		Peer: func(context.Context, string) (OriginalFile, error) {
			return nil, &net.OpError{Op: "dial", Net: "tcp", Err: errors.New("refused")}
		},
		Relay: func(context.Context, string) (OriginalFile, error) {
			relay++
			return memOriginal([]byte("relay")), nil
		},
	})
	if err != nil || route != FileRelay || relay != 1 || file.Size() != 5 {
		t.Fatalf("relay %s %v %d", route, err, relay)
	}
	body, readErr := io.ReadAll(file)
	if readErr != nil || string(body) != "relay" {
		t.Fatal(readErr, body)
	}
	_ = file.Close()

	calls := 0
	_, route, err = FetchFile(ctx, path, FilePlan{
		Direct: func(context.Context, string) (OriginalFile, error) {
			return memOriginal([]byte("x")), ErrFileDenied
		},
		Peer: func(context.Context, string) (OriginalFile, error) {
			calls++
			return nil, nil
		},
	})
	if !errors.Is(err, ErrFileDenied) || route != FileDirect || calls != 0 {
		t.Fatalf("denied %s %v %d", route, err, calls)
	}
	for _, stop := range []error{ErrFileLimit, ErrFileSpace, ErrFileIncomplete, context.Canceled} {
		next := 0
		_, _, err = FetchFile(ctx, path, FilePlan{
			Direct: func(context.Context, string) (OriginalFile, error) {
				return memOriginal([]byte("x")), stop
			},
			Relay: func(context.Context, string) (OriginalFile, error) {
				next++
				return memOriginal([]byte("no")), nil
			},
		})
		if !errors.Is(err, stop) || next != 0 {
			t.Fatalf("%v continued %d", stop, next)
		}
	}
}

func roundTripShare(t *testing.T, payload []byte) OriginalFile {
	t.Helper()
	file, err := ReadShareFile(streamOf(t, payload))
	if err != nil {
		t.Fatal(err)
	}
	return file
}

func streamOf(t *testing.T, payload []byte) io.Reader {
	t.Helper()
	left, right := net.Pipe()
	go func() {
		err := WriteShareFrames(left, pullShareName, bytes.NewReader(payload), len(payload))
		if err != nil {
			_ = left.Close()
			return
		}
		_ = left.Close()
	}()
	t.Cleanup(func() { _ = right.Close() })
	return right
}

func shareStream(t *testing.T, frames ...Frame) io.Reader {
	t.Helper()
	var buf bytes.Buffer
	for _, frame := range frames {
		if err := writeStreamFrame(&buf, frame); err != nil {
			t.Fatal(err)
		}
	}
	return &buf
}

func leftover(t *testing.T, dir string) bool {
	t.Helper()
	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	return len(entries) != 0
}

func stagedPath(t *testing.T, file OriginalFile) string {
	t.Helper()
	owned, ok := file.(*ownedFile)
	if !ok || owned.path == "" {
		t.Fatalf("path %T", file)
	}
	return owned.path
}

type memoryOriginal struct {
	r     *bytes.Reader
	size  int64
	path  string
	close int
}

func memOriginal(body []byte) *memoryOriginal {
	f, err := os.CreateTemp("", "ps-mem-")
	if err != nil {
		panic(err)
	}
	name := f.Name()
	_ = f.Close()
	return &memoryOriginal{r: bytes.NewReader(body), size: int64(len(body)), path: name}
}

func (m *memoryOriginal) Read(p []byte) (int, error) { return m.r.Read(p) }
func (m *memoryOriginal) Size() int64                { return m.size }
func (m *memoryOriginal) Close() error {
	m.close++
	if m.path != "" {
		err := os.Remove(m.path)
		m.path = ""
		return err
	}
	return nil
}

func TestMemoryOriginalCloseIsIdempotent(t *testing.T) {
	file := memOriginal([]byte("abc"))
	path := file.path
	if err := file.Close(); err != nil {
		t.Fatal(err)
	}
	if err := file.Close(); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(path); !os.IsNotExist(err) {
		t.Fatal(err)
	}
	_ = filepath.Base(path)
}

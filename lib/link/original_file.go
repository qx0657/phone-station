package link

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"sync"
	"syscall"
)

// OriginalFile is one verified, read-only original positioned at byte zero.
// Close is idempotent and removes the temp file. A non-nil error never
// accompanies a live handle: the producer already reclaimed it.
type OriginalFile interface {
	io.ReadCloser
	Size() int64
}

// OriginalFetcher reads one original from a single route.
type OriginalFetcher func(context.Context, string) (OriginalFile, error)

// FilePlan lists the routes a resolver may try, in order.
type FilePlan struct {
	Direct OriginalFetcher
	Peer   OriginalFetcher
	Relay  OriginalFetcher
}

// FileRoute names the route that delivered an original.
type FileRoute string

const (
	FileDirect FileRoute = "direct"
	FilePeer   FileRoute = "peer"
	FileRelay  FileRoute = "relay"
)

// OriginalAccess is the session pull that hands over a verified file.
type OriginalAccess interface {
	PullFile(context.Context, string) (OriginalFile, error)
}

// FileResolver tries direct, then peer, then relay.
type FileResolver interface {
	FetchFile(context.Context, string, FilePlan) (OriginalFile, FileRoute, error)
}

// ErrFileDenied, ErrFileLimit, ErrFileSpace and ErrFileIncomplete stop a
// route walk. They are not retried on the next path.
var (
	ErrFileDenied     = errors.New("file denied")
	ErrFileLimit      = errors.New("file limit")
	ErrFileSpace      = errors.New("file space")
	ErrFileIncomplete = errors.New("file incomplete")
)

var shareWrite = func(w io.Writer, p []byte) error {
	for len(p) > 0 {
		n, err := w.Write(p)
		p = p[n:]
		if err != nil {
			return err
		}
		if n == 0 {
			return io.ErrShortWrite
		}
	}
	return nil
}

var shareSeek = func(f *os.File) error {
	_, err := f.Seek(0, io.SeekStart)
	return err
}

var shareTempDir = func() string { return "" }

// admitShare reports whether adding n bytes still fits the declared size and MaxShareBytes.
// The check happens before those bytes are written. A declared length above the cap is refused
// even when n is zero, so an oversized header never opens a body.
func admitShare(declared, got, n int64) error {
	if declared < 0 || declared > MaxShareBytes {
		return ErrFileLimit
	}
	if n < 0 || got < 0 || got > declared || n > declared-got {
		return ErrFileLimit
	}
	return nil
}

// ReadShareFile writes share frames into a private temp file and returns it
// only when the end frame and the declared length agree. Any failure removes
// that file and returns no handle.
func ReadShareFile(r io.Reader) (OriginalFile, error) {
	declared, err := readShareHeader(r)
	if err != nil {
		return nil, err
	}
	if err := admitShare(declared, 0, 0); err != nil {
		return nil, err
	}
	raw, err := os.CreateTemp(shareTempDir(), "ps-share-")
	if err != nil {
		return nil, err
	}
	owned := &ownedFile{file: raw, path: raw.Name()}
	delivered := false
	defer func() {
		if !delivered {
			_ = owned.Close()
		}
	}()
	got, err := readShareBody(r, raw, declared)
	if errors.Is(err, syscall.ENOSPC) {
		return nil, ErrFileSpace
	}
	if err != nil {
		return nil, err
	}
	if err := shareSeek(raw); err != nil {
		return nil, err
	}
	owned.size = got
	delivered = true
	return owned, nil
}

func readShareHeader(r io.Reader) (int64, error) {
	headerFrame, err := readStreamFrame(r)
	if err != nil {
		return 0, err
	}
	if headerFrame.Kind != KindMessage {
		return 0, errors.New("share")
	}
	var header struct {
		Type string `json:"type"`
		Name string `json:"name"`
		Size int    `json:"size"`
	}
	if json.Unmarshal(headerFrame.Payload, &header) != nil || header.Type != "share" || header.Name == "" || header.Size < 0 {
		return 0, errors.New("share")
	}
	return int64(header.Size), nil
}

func readShareBody(r io.Reader, w io.Writer, declared int64) (int64, error) {
	var got int64
	ended := false
	for {
		frame, err := readStreamFrame(r)
		if err != nil {
			if errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF) {
				return 0, ErrFileIncomplete
			}
			return 0, err
		}
		if frame.Kind != KindData || frame.Channel != 7 {
			return 0, errors.New("share")
		}
		n := int64(len(frame.Payload))
		if err := admitShare(declared, got, n); err != nil {
			return 0, err
		}
		if n > 0 {
			if err := shareWrite(w, frame.Payload); err != nil {
				return 0, err
			}
		}
		got += n
		if frame.Flags&FlagEnd != 0 {
			ended = true
			break
		}
	}
	if !ended || got != declared {
		return 0, ErrFileIncomplete
	}
	return got, nil
}

type ownedFile struct {
	file   *os.File
	path   string
	dir    string
	size   int64
	once   sync.Once
	closed error
}

func (o *ownedFile) Read(p []byte) (int, error) {
	if o.file == nil {
		return 0, os.ErrClosed
	}
	return o.file.Read(p)
}

func (o *ownedFile) Size() int64 { return o.size }

func (o *ownedFile) Close() error {
	o.once.Do(func() {
		if o.file != nil {
			o.closed = o.file.Close()
			o.file = nil
		}
		if o.path != "" {
			if err := os.Remove(o.path); err != nil && !os.IsNotExist(err) && o.closed == nil {
				o.closed = err
			}
		}
		if o.dir != "" {
			if err := os.RemoveAll(o.dir); err != nil && o.closed == nil {
				o.closed = err
			}
		}
	})
	return o.closed
}

func discardOriginal(file OriginalFile) {
	if file != nil {
		_ = file.Close()
	}
}

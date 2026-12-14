package link

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"path"
	"path/filepath"
	"strings"
	"time"
)

// pullShareName is the share-header name for a file the Mac asked to read.
// The phone path stays in the call. The bytes are the existing KindData stream.
const pullShareName = "pull.bin"

const phoneHome = "/storage/emulated/0"

// DropPhonePath is where a Mac drag lands. The name is one file component.
func DropPhonePath(name string) (string, error) {
	clean, err := fileName(name)
	if err != nil {
		return "", err
	}
	return phoneHome + "/Download/手机工位/" + clean, nil
}

// ShareMacName is the file name a phone share offers to the Mac.
func ShareMacName(phonePath string) (string, error) {
	normal, err := phoneFile(phonePath)
	if err != nil {
		return "", err
	}
	return path.Base(normal), nil
}

// ResumeOffset reports that a share starts over. The header has no offset, and a partial file is removed.
func ResumeOffset(toPhone bool, have, size int) (int, error) {
	if have < 0 || size < 0 || have > size {
		return 0, errors.New("share")
	}
	_ = toPhone
	return 0, nil
}

// MaxShareBytes is the largest file a share header can name. The size field is a signed 32-bit length.
const MaxShareBytes = 1<<31 - 1

// legacyByteLimit is the largest body the old []byte adapters may allocate.
// A larger original stays on OriginalFile and is never copied into a slice.
const legacyByteLimit = 8 << 20

// DataFrames splits a payload into KindData frames. The last frame ends the stream.
func DataFrames(channel uint32, payload []byte, limit int) ([]Frame, error) {
	return dataFrames(channel, payload, limit, true)
}

// dataFrames splits one window of a file. endStream is set only on the last window.
// A finished window that is not the end of the file uses flags 0, so the stream stays open for the next grant.
func dataFrames(channel uint32, payload []byte, limit int, endStream bool) ([]Frame, error) {
	if channel == 0 || limit <= 0 {
		return nil, errors.New("share")
	}
	if len(payload) == 0 {
		flags := byte(0)
		if endStream {
			flags = FlagEnd
		}
		return []Frame{{Kind: KindData, Flags: flags, Channel: channel}}, nil
	}
	frames := make([]Frame, 0, len(payload)/limit+1)
	for off := 0; off < len(payload); {
		next := off + limit
		if next > len(payload) {
			next = len(payload)
		}
		flags := byte(FlagMore)
		if next == len(payload) {
			if endStream {
				flags = FlagEnd
			} else {
				flags = 0
			}
		}
		frames = append(frames, Frame{
			Kind: KindData, Flags: flags, Channel: channel,
			Payload: append([]byte(nil), payload[off:next]...),
		})
		off = next
	}
	return frames, nil
}

// PutFile sends one file to the phone's Download directory. The bytes ride KindData.
// A file larger than the initial window is several messages on one stream. Only the last ends the stream.
// The sender waits for the receiver to consume each window before queuing the next.
func (s *LocalSession) PutFile(ctx context.Context, name string, body []byte) error {
	if body == nil {
		body = []byte{}
	}
	return s.PutReader(ctx, name, bytes.NewReader(body), len(body))
}

// PutReader streams size bytes. The reader is pulled one send-window at a time, not buffered whole.
func (s *LocalSession) PutReader(ctx context.Context, name string, body io.Reader, size int) error {
	if s.Ended() {
		return errors.New("ended")
	}
	if body == nil || size < 0 || size > MaxShareBytes {
		return errors.New("share")
	}
	header, channel, err := shareHeader(name, size, s.nextShareChannel())
	if err != nil {
		return err
	}
	s.startInbox()
	wait := make(chan wireMsg, 1)
	s.inbox.mu.Lock()
	if s.inbox.err != nil {
		s.inbox.mu.Unlock()
		return s.inbox.err
	}
	s.inbox.share = wait
	s.inbox.mu.Unlock()
	if err := s.Send(header); err != nil {
		s.cancelShare(wait)
		return err
	}
	s.engineMu.Lock()
	err = s.engine.Open(uint32(channel))
	s.engineMu.Unlock()
	if err != nil {
		s.cancelShare(wait)
		return err
	}
	if err := s.writeShare(ctx, uint32(channel), body, size); err != nil {
		s.cancelShare(wait)
		return err
	}
	timer := time.NewTimer(5 * time.Second)
	if deadline, ok := ctx.Deadline(); ok {
		timer.Stop()
		timer = time.NewTimer(time.Until(deadline))
	}
	defer timer.Stop()
	select {
	case msg, ok := <-wait:
		if !ok || msg.Type != "shared" || msg.Name != name || msg.Size != size {
			return errors.New("share")
		}
		return nil
	case <-ctx.Done():
		s.cancelShare(wait)
		return ctx.Err()
	case <-timer.C:
		s.cancelShare(wait)
		return errors.New("share")
	}
}

func (s *LocalSession) writeShare(ctx context.Context, channel uint32, body io.Reader, size int) error {
	sent := 0
	for sent < size || size == 0 {
		if err := ctx.Err(); err != nil {
			return err
		}
		s.engineMu.Lock()
		credit := s.engine.SendCredit(channel)
		if size > 0 && credit == 0 {
			s.engineMu.Unlock()
			if err := s.waitShareCredit(ctx); err != nil {
				return err
			}
			continue
		}
		n := credit
		last := size == 0 || sent+n >= size
		if size > 0 && n > size-sent {
			n = size - sent
		}
		if size == 0 {
			n = 0
		}
		buf := make([]byte, n)
		s.engineMu.Unlock()
		if n > 0 {
			if _, err := io.ReadFull(body, buf); err != nil {
				return err
			}
		}
		frames, err := dataFrames(channel, buf, MainPayload, last)
		if err != nil {
			return err
		}
		s.engineMu.Lock()
		for _, frame := range frames {
			if err := s.engine.Send(PriorityFile, frame); err != nil {
				s.engineMu.Unlock()
				return err
			}
		}
		err = s.flush()
		s.engineMu.Unlock()
		if err != nil {
			return err
		}
		sent += n
		if size == 0 || sent >= size {
			return nil
		}
	}
	return nil
}

func (s *LocalSession) waitShareCredit(ctx context.Context) error {
	timer := time.NewTimer(20 * time.Second)
	defer timer.Stop()
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-timer.C:
		return errors.New("share")
	case <-s.engine.creditWait:
		return nil
	}
}

func (s *LocalSession) nextShareChannel() int {
	s.engineMu.Lock()
	defer s.engineMu.Unlock()
	if s.shareChannel < 7 {
		if s.engine.fromMac {
			s.shareChannel = 7
		} else {
			s.shareChannel = 8
		}
	}
	channel := s.shareChannel
	s.shareChannel += 2
	return channel
}

// SetShareDir is where a file offered by the phone is written. An empty dir refuses offers.
// ShareOpen reads one phone file for an outbound share. The session never listens.
type ShareOpen func(path string) (io.ReadCloser, int, error)

// SetShareSource is how a phone session answers file.pull. A nil source refuses.
func (s *LocalSession) SetShareSource(open ShareOpen) {
	s.mu.Lock()
	s.shareOpen = open
	s.mu.Unlock()
	if open != nil {
		s.startInbox()
	}
}

// SetPeerDialer replaces the outbound socket for one original.
// The signaled address still comes from PeerCandidate. This never listens.
func (s *LocalSession) SetPeerDialer(dial func(context.Context, string) (net.Conn, error)) {
	s.mu.Lock()
	s.peerDial = dial
	s.mu.Unlock()
	s.startInbox()
}

var pullTempRoot = func() string { return "" }

// Pull is the byte adapter over PullFile. It refuses before allocating when
// the verified file is larger than 8 MiB. Larger originals use PullFile.
func (s *LocalSession) Pull(ctx context.Context, phonePath string) ([]byte, error) {
	file, err := s.PullFile(ctx, phonePath)
	if err != nil {
		return nil, err
	}
	defer file.Close()
	if file.Size() > legacyByteLimit {
		return nil, ErrFileLimit
	}
	if file.Size() == 0 {
		return []byte{}, nil
	}
	buf := make([]byte, file.Size())
	if _, err := io.ReadFull(file, buf); err != nil {
		return nil, err
	}
	return buf, nil
}

// PullFile asks the phone for one file. On success the caller owns the temp
// file and must Close it. On failure every temp made for this attempt is gone,
// and the session can pull again.
func (s *LocalSession) PullFile(ctx context.Context, phonePath string) (OriginalFile, error) {
	if _, err := phoneFile(phonePath); err != nil {
		return nil, err
	}
	dir, err := os.MkdirTemp(pullTempRoot(), "ps-pull-")
	if err != nil {
		return nil, err
	}
	raw, err := os.OpenFile(filepath.Join(dir, pullShareName), os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		_ = os.RemoveAll(dir)
		return nil, err
	}
	owned := &ownedFile{file: raw, dir: dir}
	delivered := false
	defer func() {
		if !delivered {
			_ = owned.Close()
		}
	}()
	s.startInbox()
	s.inbox.mu.Lock()
	if s.inbox.pullName != "" {
		s.inbox.mu.Unlock()
		return nil, errors.New("share")
	}
	s.inbox.pullName = pullShareName
	s.inbox.pullFile = raw
	s.inbox.mu.Unlock()
	defer func() {
		s.inbox.mu.Lock()
		s.inbox.pullName = ""
		s.inbox.pullFile = nil
		s.inbox.mu.Unlock()
	}()
	params, err := json.Marshal(struct {
		Path string `json:"path"`
	}{phonePath})
	if err != nil {
		return nil, err
	}
	state, body, err := s.Call(ctx, newShareOp(), "file.pull", params)
	if err != nil {
		return nil, err
	}
	if ctx.Err() != nil {
		return nil, ctx.Err()
	}
	if state != "complete" {
		return nil, errors.New("share")
	}
	info, err := raw.Stat()
	if err != nil {
		return nil, err
	}
	var reply struct {
		Size int64 `json:"size"`
	}
	if json.Unmarshal(body, &reply) != nil || reply.Size < 0 || reply.Size != info.Size() || reply.Size > MaxShareBytes {
		return nil, ErrFileIncomplete
	}
	if err := shareSeek(raw); err != nil {
		return nil, err
	}
	owned.size = reply.Size
	delivered = true
	return owned, nil
}

// PeerAddress tells the phone which address to dial and returns the phone's candidate.
// The reply carries no file bytes. An empty candidate is refused.
func (s *LocalSession) PeerAddress(ctx context.Context, phonePath, local string) (string, error) {
	if _, err := phoneFile(phonePath); err != nil {
		return "", err
	}
	if local == "" {
		return "", errPeer
	}
	params, err := json.Marshal(struct {
		Path    string `json:"path"`
		Address string `json:"address"`
	}{phonePath, local})
	if err != nil {
		return "", err
	}
	state, body, err := s.Call(ctx, newShareOp(), "file.peer", params)
	if err != nil || state != "complete" {
		return "", errPeer
	}
	var reply struct {
		Address string `json:"address"`
	}
	if json.Unmarshal(body, &reply) != nil || reply.Address == "" {
		return "", errPeer
	}
	return reply.Address, nil
}

func (s *LocalSession) answerShare(msg wireMsg) {
	if msg.Method != "file.pull" && msg.Method != "file.peer" {
		return
	}
	go s.finishShare(msg)
}

func (s *LocalSession) finishShare(msg wireMsg) {
	raw, err := base64.StdEncoding.DecodeString(msg.Params)
	if err != nil {
		s.replyResult(msg.Op, "failed", nil)
		return
	}
	var req struct {
		Path    string `json:"path"`
		Address string `json:"address"`
	}
	if json.Unmarshal(raw, &req) != nil || req.Path == "" {
		s.replyResult(msg.Op, "failed", nil)
		return
	}
	s.mu.Lock()
	open := s.shareOpen
	dial := s.peerDial
	s.mu.Unlock()
	if msg.Method == "file.peer" {
		mine, err := PeerCandidate()
		if err != nil {
			s.replyResult(msg.Op, "failed", nil)
			return
		}
		address := mine.Address
		mine.Close()
		if req.Address != "" {
			conn, dialErr := DialPeer(context.Background(), req.Address, dial)
			if dialErr == nil && open != nil {
				go s.writeConn(conn, req.Path, open)
			} else if conn != nil {
				conn.Close()
			}
		}
		body, _ := json.Marshal(struct {
			Address string `json:"address"`
		}{address})
		s.replyResult(msg.Op, "complete", body)
		return
	}
	if open == nil {
		s.replyResult(msg.Op, "failed", nil)
		return
	}
	rc, size, err := open(req.Path)
	if err != nil {
		s.replyResult(msg.Op, "failed", nil)
		return
	}
	defer rc.Close()
	if err := s.PutReader(context.Background(), pullShareName, rc, size); err != nil {
		s.replyResult(msg.Op, "failed", nil)
		return
	}
	s.replyResult(msg.Op, "complete", []byte(fmt.Sprintf(`{"size":%d}`, size)))
}

func (s *LocalSession) writeConn(conn net.Conn, phonePath string, open ShareOpen) {
	defer conn.Close()
	if open == nil {
		return
	}
	rc, size, err := open(phonePath)
	if err != nil {
		return
	}
	defer rc.Close()
	_ = WriteShareFrames(conn, pullShareName, rc, size)
}

func (s *LocalSession) replyResult(op, state string, body []byte) {
	payload, err := json.Marshal(wireMsg{
		Type: "result", Op: op, State: state, Result: base64.StdEncoding.EncodeToString(body),
	})
	if err != nil {
		return
	}
	_ = s.Send(payload)
}

func newShareOp() string {
	var buf [16]byte
	_, _ = rand.Read(buf[:])
	return hex.EncodeToString(buf[:])
}

// WriteShareFrames writes one existing share header and its KindData frames onto a raw stream.
// A 4-byte length keeps each frame whole. The phone does not listen on this path.
func WriteShareFrames(w io.Writer, name string, r io.Reader, size int) error {
	if r == nil || size < 0 || size > MaxShareBytes {
		return errors.New("share")
	}
	header, _, err := shareHeader(name, size, 7)
	if err != nil {
		return err
	}
	if err := writeStreamFrame(w, Frame{Kind: KindMessage, Payload: header}); err != nil {
		return err
	}
	sent := 0
	seq := uint64(1)
	for sent < size || size == 0 {
		n := MainPayload
		if size > 0 && n > size-sent {
			n = size - sent
		}
		if size == 0 {
			n = 0
		}
		buf := make([]byte, n)
		if n > 0 {
			if _, err := io.ReadFull(r, buf); err != nil {
				return err
			}
		}
		last := size == 0 || sent+n == size
		flags := byte(FlagMore)
		if last {
			flags = FlagEnd
		}
		if err := writeStreamFrame(w, Frame{Kind: KindData, Flags: flags, Channel: 7, Seq: seq, Payload: buf}); err != nil {
			return err
		}
		sent += n
		seq++
		if size == 0 || sent >= size {
			return nil
		}
	}
	return nil
}

// ReadShareFrames is the byte adapter over ReadShareFile.
// It refuses before allocating when the verified file is larger than 8 MiB.
func ReadShareFrames(r io.Reader) ([]byte, error) {
	file, err := ReadShareFile(r)
	if err != nil {
		return nil, err
	}
	defer file.Close()
	if file.Size() > legacyByteLimit {
		return nil, ErrFileLimit
	}
	if file.Size() == 0 {
		return []byte{}, nil
	}
	buf := make([]byte, file.Size())
	if _, err := io.ReadFull(file, buf); err != nil {
		return nil, err
	}
	return buf, nil
}

func writeStreamFrame(w io.Writer, frame Frame) error {
	raw, err := Encode(frame, MainPayload)
	if err != nil {
		return err
	}
	var prefix [4]byte
	binary.BigEndian.PutUint32(prefix[:], uint32(len(raw)))
	if err := writeFull(w, prefix[:]); err != nil {
		return err
	}
	return writeFull(w, raw)
}

func readStreamFrame(r io.Reader) (Frame, error) {
	var prefix [4]byte
	if _, err := io.ReadFull(r, prefix[:]); err != nil {
		return Frame{}, err
	}
	n := binary.BigEndian.Uint32(prefix[:])
	if n < HeaderSize || n > HeaderSize+MainPayload {
		return Frame{}, errors.New("share")
	}
	buf := make([]byte, n)
	if _, err := io.ReadFull(r, buf); err != nil {
		return Frame{}, err
	}
	return Decode(buf, MainPayload)
}

func writeFull(w io.Writer, p []byte) error {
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

func (s *LocalSession) SetShareDir(dir string) {
	s.mu.Lock()
	s.shareDir = dir
	s.mu.Unlock()
	if dir != "" {
		s.startInbox()
	}
}

func (s *LocalSession) noteShare(msg wireMsg) {
	if s.claimPull(msg) {
		return
	}
	s.mu.Lock()
	dir := s.shareDir
	s.mu.Unlock()
	if dir == "" || msg.Channel < 7 || msg.Channel > 63 || msg.Size < 0 || msg.Size > MaxShareBytes {
		_ = s.Send([]byte(`{"type":"share-error","code":"share"}`))
		return
	}
	if _, err := DropPhonePath(msg.Name); err != nil {
		_ = s.Send([]byte(`{"type":"share-error","code":"share"}`))
		return
	}
	file, err := os.OpenFile(filepath.Join(dir, msg.Name), os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o600)
	if err != nil {
		_ = s.Send([]byte(`{"type":"share-error","code":"share"}`))
		return
	}
	s.inbox.mu.Lock()
	if s.inbox.pendingFile != nil {
		_ = s.inbox.pendingFile.Close()
	}
	s.inbox.pendingName = msg.Name
	s.inbox.pendingSize = msg.Size
	s.inbox.pendingChannel = msg.Channel
	s.inbox.pendingGot = 0
	s.inbox.pendingFile = file
	s.inbox.mu.Unlock()
}

func (s *LocalSession) claimPull(msg wireMsg) bool {
	if msg.Channel < 7 || msg.Channel > 63 || msg.Size < 0 || msg.Size > MaxShareBytes || msg.Name == "" {
		return false
	}
	s.inbox.mu.Lock()
	defer s.inbox.mu.Unlock()
	if s.inbox.pullName == "" || msg.Name != s.inbox.pullName || s.inbox.pullFile == nil {
		return false
	}
	if s.inbox.pendingFile != nil && s.inbox.pendingFile != s.inbox.pullFile {
		_ = s.inbox.pendingFile.Close()
	}
	s.inbox.pendingName = msg.Name
	s.inbox.pendingSize = msg.Size
	s.inbox.pendingChannel = msg.Channel
	s.inbox.pendingGot = 0
	s.inbox.pendingFile = s.inbox.pullFile
	return true
}

func (s *LocalSession) takeShareData(channel uint32, payload []byte) {
	s.inbox.mu.Lock()
	name := s.inbox.pendingName
	size := s.inbox.pendingSize
	expect := s.inbox.pendingChannel
	file := s.inbox.pendingFile
	got := s.inbox.pendingGot
	if name == "" || file == nil || uint32(expect) != channel {
		s.inbox.mu.Unlock()
		return
	}
	if len(payload) > size-got {
		s.inbox.mu.Unlock()
		s.dropShareFile(file, name)
		_ = s.Send([]byte(`{"type":"share-error","code":"share"}`))
		return
	}
	s.inbox.mu.Unlock()
	if len(payload) > 0 {
		if _, err := file.Write(payload); err != nil {
			s.dropShareFile(file, name)
			_ = s.Send([]byte(`{"type":"share-error","code":"share"}`))
			return
		}
	}
	got += len(payload)
	if len(payload) > 0 {
		s.grantShare(channel, len(payload))
	}
	if got < size {
		s.inbox.mu.Lock()
		if s.inbox.pendingFile == file {
			s.inbox.pendingGot = got
		}
		s.inbox.mu.Unlock()
		return
	}
	s.inbox.mu.Lock()
	keep := file == s.inbox.pullFile && s.inbox.pullFile != nil
	s.inbox.mu.Unlock()
	if !keep {
		if err := file.Close(); err != nil {
			s.dropShareFile(nil, name)
			_ = s.Send([]byte(`{"type":"share-error","code":"share"}`))
			return
		}
	}
	s.inbox.mu.Lock()
	if s.inbox.pendingFile == file {
		s.inbox.pendingName = ""
		s.inbox.pendingFile = nil
		s.inbox.pendingGot = 0
	}
	s.inbox.mu.Unlock()
	_ = s.Send([]byte(fmt.Sprintf(`{"type":"shared","name":"%s","size":%d}`, name, size)))
}

func (s *LocalSession) grantShare(channel uint32, n int) {
	s.engineMu.Lock()
	defer s.engineMu.Unlock()
	if err := s.engine.Consume(channel, n); err != nil {
		return
	}
	_ = s.flush()
}

func (s *LocalSession) dropShareFile(file *os.File, name string) {
	s.inbox.mu.Lock()
	if s.inbox.pendingName == name {
		if s.inbox.pendingFile != nil && s.inbox.pendingFile != file {
			_ = s.inbox.pendingFile.Close()
		}
		s.inbox.pendingName = ""
		s.inbox.pendingFile = nil
		s.inbox.pendingGot = 0
	}
	s.inbox.mu.Unlock()
	if file != nil {
		_ = file.Close()
	}
	s.mu.Lock()
	dir := s.shareDir
	s.mu.Unlock()
	if dir != "" && name != "" {
		_ = os.Remove(filepath.Join(dir, name))
	}
}

func (s *LocalSession) cancelShare(wait chan wireMsg) {
	s.inbox.mu.Lock()
	if s.inbox.share == wait {
		s.inbox.share = nil
	}
	s.inbox.mu.Unlock()
}

func shareHeader(name string, size, channel int) ([]byte, int, error) {
	if _, err := DropPhonePath(name); err != nil {
		return nil, 0, err
	}
	for _, r := range name {
		if r < 0x20 || r > 0x7e || r == '"' || r == '\\' {
			return nil, 0, errors.New("share")
		}
	}
	if channel < 7 || channel > 63 || size < 0 || size > MaxShareBytes {
		return nil, 0, errors.New("share")
	}
	return []byte(fmt.Sprintf(`{"type":"share","name":"%s","size":%d,"channel":%d}`, name, size, channel)), channel, nil
}

func fileName(name string) (string, error) {
	if name == "" || strings.ContainsAny(name, "/\\\x00") || name == "." || name == ".." {
		return "", errors.New("share")
	}
	return name, nil
}

func phoneFile(input string) (string, error) {
	if input == "" || strings.Contains(input, "\x00") || strings.Contains(input, "\\") {
		return "", errors.New("share")
	}
	normal := path.Clean(input)
	if !strings.HasPrefix(normal, phoneHome+"/") || normal == phoneHome {
		return "", errors.New("share")
	}
	rel := strings.TrimPrefix(normal, phoneHome+"/")
	if rel == "Android" || strings.HasPrefix(rel, "Android/") {
		return "", errors.New("share")
	}
	if path.Base(normal) == "." || path.Base(normal) == "/" {
		return "", errors.New("share")
	}
	return normal, nil
}

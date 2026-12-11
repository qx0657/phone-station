package link

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"path/filepath"
	"strings"
	"time"
)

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
func (s *LocalSession) SetShareDir(dir string) {
	s.mu.Lock()
	s.shareDir = dir
	s.mu.Unlock()
	if dir != "" {
		s.startInbox()
	}
}

func (s *LocalSession) noteShare(msg wireMsg) {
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
	if err := file.Close(); err != nil {
		s.dropShareFile(nil, name)
		_ = s.Send([]byte(`{"type":"share-error","code":"share"}`))
		return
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

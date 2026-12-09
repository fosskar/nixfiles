package main

import (
	"bufio"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

const (
	maxHeaderBytes = 16 * 1024
	maxFileBytes   = 20 * 1024 * 1024
	maxFileAge     = time.Hour
	socketTimeout  = 60 * time.Second
)

var blockedExtensions = map[string]bool{
	".appimage": true,
	".bat":      true,
	".bash":     true,
	".bin":      true,
	".cmd":      true,
	".com":      true,
	".csh":      true,
	".desktop":  true,
	".elf":      true,
	".exe":      true,
	".fish":     true,
	".jar":      true,
	".js":       true,
	".ksh":      true,
	".lnk":      true,
	".mjs":      true,
	".msi":      true,
	".pl":       true,
	".ps1":      true,
	".py":       true,
	".rb":       true,
	".run":      true,
	".scr":      true,
	".sh":       true,
	".vbs":      true,
	".zsh":      true,
}

type request struct {
	Op      string `json:"op"`
	Host    string `json:"host,omitempty"`
	URL     string `json:"url,omitempty"`
	Name    string `json:"name,omitempty"`
	Size    int64  `json:"size,omitempty"`
	Urgency string `json:"urgency,omitempty"`
	Summary string `json:"summary,omitempty"`
	Body    string `json:"body,omitempty"`
}

type response struct {
	OK    bool   `json:"ok"`
	Error string `json:"error,omitempty"`
}

type serverConfig struct {
	confirmURL  bool
	confirmFile bool
	storageDir  string
	openURL     func(host, rawURL string, confirm bool) error
	confirmOpen func(host, name string, size int64) (bool, error)
	openFile    func(path string) error
	sendNotify  func(host, urgency, summary, body string) error
}

func defaultServerConfig() serverConfig {
	return serverConfig{
		confirmURL:  true,
		confirmFile: true,
		storageDir:  filepath.Join(runtimeDir(), "remote-portal"),
		openURL:     execOpenURL,
		confirmOpen: execConfirmFile,
		openFile:    execOpenFile,
		sendNotify:  execNotify,
	}
}

func runtimeDir() string {
	if d := os.Getenv("XDG_RUNTIME_DIR"); d != "" {
		return d
	}
	return fmt.Sprintf("/run/user/%d", os.Getuid())
}

func socketPath() string {
	if p := os.Getenv("REMOTE_PORTAL_SOCKET"); p != "" {
		return p
	}
	return filepath.Join(runtimeDir(), "remote-portal.sock")
}

func hasForwardedClient() bool {
	if os.Getenv("REMOTE_PORTAL_SOCKET") != "" {
		return true
	}
	matches, err := filepath.Glob(filepath.Join(runtimeDir(), "fwd", "*.remote-portal"))
	return err == nil && len(matches) > 0
}

func hostname() string {
	h, err := os.Hostname()
	if err != nil || h == "" {
		return "remote"
	}
	return sanitizeHost(h)
}

func sanitizeHost(h string) string {
	var b strings.Builder
	for _, r := range h {
		if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9') || r == '-' || r == '.' || r == '_' {
			b.WriteRune(r)
		}
		if b.Len() >= 64 {
			break
		}
	}
	if b.Len() == 0 {
		return "remote"
	}
	return b.String()
}

func validateURL(raw string) error {
	if raw == "" {
		return errors.New("empty URL")
	}
	for _, r := range raw {
		if r < 0x20 || r == 0x7f {
			return errors.New("URL contains control characters")
		}
	}
	u, err := url.Parse(raw)
	if err != nil {
		return fmt.Errorf("invalid URL: %w", err)
	}
	if u.Scheme != "http" && u.Scheme != "https" {
		return fmt.Errorf("refusing non-http(s) scheme: %q", u.Scheme)
	}
	if u.Host == "" {
		return errors.New("URL missing host")
	}
	return nil
}

func validateFilename(name string) error {
	if name == "" || name == "." || name == ".." {
		return fmt.Errorf("refusing file name: %q", name)
	}
	if len(name) > 200 {
		return errors.New("file name too long")
	}
	if strings.HasPrefix(name, ".") {
		return fmt.Errorf("refusing hidden file: %q", name)
	}
	if strings.ContainsAny(name, "/\\") {
		return fmt.Errorf("refusing path separator in file name: %q", name)
	}
	for _, r := range name {
		if r < 0x20 || r == 0x7f {
			return fmt.Errorf("refusing control character in file name: %q", name)
		}
	}
	ext := strings.ToLower(filepath.Ext(name))
	if blockedExtensions[ext] {
		return fmt.Errorf("refusing file extension: %s", ext)
	}
	return nil
}

func validateUrgency(u string) string {
	switch strings.ToLower(u) {
	case "low":
		return "low"
	case "critical":
		return "critical"
	default:
		return "normal"
	}
}

func formatSize(n int64) string {
	switch {
	case n >= 1024*1024:
		return fmt.Sprintf("%.1f MiB", float64(n)/(1024*1024))
	case n >= 1024:
		return fmt.Sprintf("%.1f KiB", float64(n)/1024)
	default:
		return fmt.Sprintf("%d B", n)
	}
}

func pruneOldFiles(dir string, maxAge time.Duration) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return
	}
	cutoff := time.Now().Add(-maxAge)
	for _, e := range entries {
		info, err := e.Info()
		if err != nil {
			continue
		}
		if info.ModTime().Before(cutoff) {
			_ = os.RemoveAll(filepath.Join(dir, e.Name()))
		}
	}
}

func randomHex(n int) (string, error) {
	buf := make([]byte, n)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return hex.EncodeToString(buf), nil
}

func writeResponse(w io.Writer, resp response) error {
	data, err := json.Marshal(resp)
	if err != nil {
		return err
	}
	data = append(data, '\n')
	_, err = w.Write(data)
	return err
}

func handleConn(conn net.Conn, cfg serverConfig) {
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(socketTimeout))

	br := bufio.NewReader(conn)
	line, err := br.ReadSlice('\n')
	if err != nil {
		if errors.Is(err, bufio.ErrBufferFull) {
			_ = writeResponse(conn, response{OK: false, Error: "request header too large"})
		}
		return
	}
	if len(line) > maxHeaderBytes {
		_ = writeResponse(conn, response{OK: false, Error: "request header too large"})
		return
	}

	var req request
	if err := json.Unmarshal(line, &req); err != nil {
		_ = writeResponse(conn, response{OK: false, Error: fmt.Sprintf("invalid request: %v", err)})
		return
	}
	host := sanitizeHost(req.Host)

	switch req.Op {
	case "open":
		if err := validateURL(req.URL); err != nil {
			_ = writeResponse(conn, response{OK: false, Error: err.Error()})
			return
		}
		if err := cfg.openURL(host, req.URL, cfg.confirmURL); err != nil {
			_ = writeResponse(conn, response{OK: false, Error: err.Error()})
			return
		}
		_ = writeResponse(conn, response{OK: true})

	case "file":
		if err := validateFilename(req.Name); err != nil {
			_ = writeResponse(conn, response{OK: false, Error: err.Error()})
			return
		}
		if req.Size < 0 || req.Size > maxFileBytes {
			_ = writeResponse(conn, response{OK: false, Error: fmt.Sprintf("file size %d exceeds limit %d", req.Size, maxFileBytes)})
			return
		}
		if err := os.MkdirAll(cfg.storageDir, 0o700); err != nil {
			_ = writeResponse(conn, response{OK: false, Error: err.Error()})
			return
		}
		pruneOldFiles(cfg.storageDir, maxFileAge)

		id, err := randomHex(8)
		if err != nil {
			_ = writeResponse(conn, response{OK: false, Error: err.Error()})
			return
		}
		dir := filepath.Join(cfg.storageDir, id)
		if err := os.Mkdir(dir, 0o700); err != nil {
			_ = writeResponse(conn, response{OK: false, Error: err.Error()})
			return
		}
		dstPath := filepath.Join(dir, req.Name)
		f, err := os.OpenFile(dstPath, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o600)
		if err != nil {
			_ = os.RemoveAll(dir)
			_ = writeResponse(conn, response{OK: false, Error: err.Error()})
			return
		}
		written, err := io.CopyN(f, br, req.Size)
		closeErr := f.Close()
		if err != nil || written != req.Size {
			_ = os.RemoveAll(dir)
			_ = writeResponse(conn, response{OK: false, Error: "truncated file upload"})
			return
		}
		if closeErr != nil {
			_ = os.RemoveAll(dir)
			_ = writeResponse(conn, response{OK: false, Error: closeErr.Error()})
			return
		}
		if err := os.Chmod(dstPath, 0o444); err != nil {
			_ = os.RemoveAll(dir)
			_ = writeResponse(conn, response{OK: false, Error: err.Error()})
			return
		}

		if cfg.confirmFile {
			// Confirmation dialog may wait for user interaction.
			_ = conn.SetDeadline(time.Time{})
			ok, err := cfg.confirmOpen(host, req.Name, req.Size)
			if err != nil {
				_ = os.RemoveAll(dir)
				_ = writeResponse(conn, response{OK: false, Error: err.Error()})
				return
			}
			if !ok {
				_ = os.RemoveAll(dir)
				_ = writeResponse(conn, response{OK: false, Error: "declined by user"})
				return
			}
		}

		if err := cfg.openFile(dstPath); err != nil {
			_ = os.RemoveAll(dir)
			_ = writeResponse(conn, response{OK: false, Error: err.Error()})
			return
		}
		_ = writeResponse(conn, response{OK: true})

	case "notify":
		summary := strings.TrimSpace(req.Summary)
		if summary == "" {
			_ = writeResponse(conn, response{OK: false, Error: "empty notification summary"})
			return
		}
		urgency := validateUrgency(req.Urgency)
		if err := cfg.sendNotify(host, urgency, summary, req.Body); err != nil {
			_ = writeResponse(conn, response{OK: false, Error: err.Error()})
			return
		}
		_ = writeResponse(conn, response{OK: true})

	default:
		_ = writeResponse(conn, response{OK: false, Error: fmt.Sprintf("unknown op: %q", req.Op)})
	}
}

func execOpenURL(_ string, rawURL string, confirm bool) error {
	if confirm {
		cmd := exec.Command(
			"busctl", "--user", "call",
			"org.freedesktop.portal.Desktop",
			"/org/freedesktop/portal/desktop",
			"org.freedesktop.portal.OpenURI",
			"OpenURI",
			"ssa{sv}", "", rawURL, "1", "ask", "b", "true",
		)
		if out, err := cmd.CombinedOutput(); err == nil {
			return nil
		} else {
			return fmt.Errorf("portal OpenURI failed: %s", strings.TrimSpace(string(out)))
		}
	}
	cmd := exec.Command("xdg-open", rawURL)
	if out, err := cmd.CombinedOutput(); err != nil {
		return fmt.Errorf("xdg-open failed: %s", strings.TrimSpace(string(out)))
	}
	return nil
}

func execConfirmFile(host, name string, size int64) (bool, error) {
	cmd := exec.Command(
		"zenity", "--question",
		"--title", fmt.Sprintf("remote-portal@%s", host),
		"--text", fmt.Sprintf("Open file %q (%s) from %s?", name, formatSize(size), host),
		"--no-markup",
	)
	err := cmd.Run()
	if err == nil {
		return true, nil
	}
	var exitErr *exec.ExitError
	if errors.As(err, &exitErr) && (exitErr.ExitCode() == 1 || exitErr.ExitCode() == 5) {
		return false, nil
	}
	return false, fmt.Errorf("confirmation dialog failed: %w", err)
}

func execOpenFile(path string) error {
	cmd := exec.Command("xdg-open", path)
	if out, err := cmd.CombinedOutput(); err != nil {
		return fmt.Errorf("xdg-open failed: %s", strings.TrimSpace(string(out)))
	}
	return nil
}

func execNotify(host, urgency, summary, body string) error {
	args := []string{
		"-a", fmt.Sprintf("remote-portal@%s", host),
		"-u", urgency,
		"--",
		summary,
	}
	if body != "" {
		args = append(args, body)
	}
	cmd := exec.Command("notify-send", args...)
	if out, err := cmd.CombinedOutput(); err != nil {
		return fmt.Errorf("notify-send failed: %s", strings.TrimSpace(string(out)))
	}
	return nil
}

func sendRequest(sock string, req request, body io.Reader) error {
	conn, err := net.DialTimeout("unix", sock, 5*time.Second)
	if err != nil {
		return fmt.Errorf("connect %s: %w", sock, err)
	}
	defer conn.Close()

	header, err := json.Marshal(req)
	if err != nil {
		return err
	}
	header = append(header, '\n')
	if _, err := conn.Write(header); err != nil {
		return err
	}
	if body != nil {
		if _, err := io.CopyN(conn, body, req.Size); err != nil {
			return err
		}
	}
	if uc, ok := conn.(*net.UnixConn); ok {
		_ = uc.CloseWrite()
	}

	br := bufio.NewReader(conn)
	line, err := br.ReadSlice('\n')
	if err != nil {
		return fmt.Errorf("no response from client: %w", err)
	}
	var resp response
	if err := json.Unmarshal(line, &resp); err != nil {
		return fmt.Errorf("invalid response: %w", err)
	}
	if !resp.OK {
		return errors.New(resp.Error)
	}
	return nil
}

func cmdOpen(arg string) error {
	if !hasForwardedClient() {
		return fmt.Errorf("no forwarded client socket; open manually: %s", arg)
	}

	var localPath string
	switch {
	case strings.HasPrefix(arg, "file://"):
		localPath = strings.TrimPrefix(arg, "file://")
	case strings.HasPrefix(arg, "/"), strings.HasPrefix(arg, "./"), strings.HasPrefix(arg, "../"):
		localPath = arg
	}

	if localPath != "" {
		info, err := os.Stat(localPath)
		if err != nil {
			return fmt.Errorf("cannot read file %s: %w", localPath, err)
		}
		if info.IsDir() {
			return fmt.Errorf("cannot open directory: %s", localPath)
		}
		if info.Size() > maxFileBytes {
			return fmt.Errorf("file %s (%s) exceeds %s limit", localPath, formatSize(info.Size()), formatSize(maxFileBytes))
		}
		name := filepath.Base(localPath)
		if err := validateFilename(name); err != nil {
			return err
		}
		f, err := os.Open(localPath)
		if err != nil {
			return err
		}
		defer f.Close()
		req := request{
			Op:   "file",
			Host: hostname(),
			Name: name,
			Size: info.Size(),
		}
		return sendRequest(socketPath(), req, f)
	}

	if err := validateURL(arg); err != nil {
		return err
	}
	req := request{
		Op:   "open",
		Host: hostname(),
		URL:  arg,
	}
	return sendRequest(socketPath(), req, nil)
}

func parseNotifyArgs(args []string) (urgency, summary, body string, err error) {
	urgency = "normal"
	var pos []string
	for i := 0; i < len(args); i++ {
		a := args[i]
		if a == "--" {
			pos = append(pos, args[i+1:]...)
			break
		}
		switch {
		case a == "-u" || a == "--urgency":
			if i+1 >= len(args) {
				return "", "", "", errors.New("missing value for --urgency")
			}
			i++
			urgency = validateUrgency(args[i])
		case strings.HasPrefix(a, "--urgency="):
			urgency = validateUrgency(strings.TrimPrefix(a, "--urgency="))
		case a == "-t" || a == "--expire-time" || a == "-a" || a == "--app-name" || a == "-i" || a == "--icon" || a == "-c" || a == "--category" || a == "-h" || a == "--hint" || a == "-r" || a == "--replace-id":
			// Accept and ignore extra notify-send value flags for compatibility.
			if i+1 < len(args) {
				i++
			}
		case strings.HasPrefix(a, "-"):
			// Ignore boolean or --key=val compatibility flags.
		default:
			pos = append(pos, a)
		}
	}
	if len(pos) == 0 {
		return "", "", "", errors.New("usage: remote-portal notify [-u low|normal|critical] <summary> [body]")
	}
	summary = pos[0]
	if len(pos) > 1 {
		body = strings.Join(pos[1:], " ")
	}
	return urgency, summary, body, nil
}

func cmdNotify(args []string) error {
	urgency, summary, body, err := parseNotifyArgs(args)
	if err != nil {
		return err
	}
	if !hasForwardedClient() {
		return errors.New("no forwarded client socket")
	}
	req := request{
		Op:      "notify",
		Host:    hostname(),
		Urgency: urgency,
		Summary: summary,
		Body:    body,
	}
	return sendRequest(socketPath(), req, nil)
}

func cmdServe(args []string) error {
	cfg := defaultServerConfig()
	for _, a := range args {
		switch a {
		case "--no-confirm":
			cfg.confirmURL = false
			cfg.confirmFile = false
		case "--no-confirm-url":
			cfg.confirmURL = false
		case "--no-confirm-file":
			cfg.confirmFile = false
		default:
			return fmt.Errorf("unknown serve flag: %s", a)
		}
	}
	conn, err := net.FileConn(os.Stdin)
	if err != nil {
		return fmt.Errorf("failed to attach systemd socket on stdin: %w", err)
	}
	handleConn(conn, cfg)
	return nil
}

func main() {
	if len(os.Args) < 2 {
		fmt.Fprintln(os.Stderr, "usage: remote-portal <url|file> | open <url|file> | notify <summary> [body] | serve")
		os.Exit(2)
	}

	var err error
	switch os.Args[1] {
	case "serve":
		err = cmdServe(os.Args[2:])
	case "notify":
		err = cmdNotify(os.Args[2:])
	case "open":
		if len(os.Args) < 3 {
			err = errors.New("usage: remote-portal open <url|file>")
		} else {
			err = cmdOpen(os.Args[2])
		}
	default:
		err = cmdOpen(os.Args[1])
	}

	if err != nil {
		fmt.Fprintf(os.Stderr, "remote-portal: %v\n", err)
		os.Exit(1)
	}
}

package main

import (
	"bytes"
	"net"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestValidateURL(t *testing.T) {
	for _, ok := range []string{
		"https://example.com/auth?code=123",
		"http://localhost:8080/callback",
	} {
		if err := validateURL(ok); err != nil {
			t.Errorf("expected %q valid, got %v", ok, err)
		}
	}
	for _, bad := range []string{
		"",
		"file:///etc/passwd",
		"javascript:alert(1)",
		"https://example.com/a\nb",
		"https://",
	} {
		if err := validateURL(bad); err == nil {
			t.Errorf("expected %q invalid", bad)
		}
	}
}

func TestValidateFilename(t *testing.T) {
	for _, ok := range []string{"report.pdf", "index.html", "photo_1.png"} {
		if err := validateFilename(ok); err != nil {
			t.Errorf("expected %q valid, got %v", ok, err)
		}
	}
	for _, bad := range []string{
		"",
		".",
		"..",
		".bashrc",
		"a/b.txt",
		"evil.desktop",
		"run.sh",
		"app.AppImage",
		"bad\nname.txt",
	} {
		if err := validateFilename(bad); err == nil {
			t.Errorf("expected %q invalid", bad)
		}
	}
}

func TestParseNotifyArgs(t *testing.T) {
	u, s, b, err := parseNotifyArgs([]string{"-u", "critical", "-a", "ignored", "Build failed", "nixworker"})
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if u != "critical" || s != "Build failed" || b != "nixworker" {
		t.Fatalf("got (%q, %q, %q)", u, s, b)
	}
}

func startTestServer(t *testing.T, cfg serverConfig) string {
	t.Helper()
	sock := filepath.Join(t.TempDir(), "remote-open.sock")
	ln, err := net.Listen("unix", sock)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = ln.Close() })
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go handleConn(c, cfg)
		}
	}()
	return sock
}

func TestRoundTripOpenFileNotify(t *testing.T) {
	var gotURL, gotFile, gotNotify string
	storage := filepath.Join(t.TempDir(), "store")
	cfg := serverConfig{
		confirmURL:  true,
		confirmFile: true,
		storageDir:  storage,
		openURL: func(host, rawURL string, confirm bool) error {
			gotURL = host + "|" + rawURL
			return nil
		},
		confirmOpen: func(host, name string, size int64) (bool, error) {
			return true, nil
		},
		openFile: func(path string) error {
			gotFile = path
			return nil
		},
		sendNotify: func(host, urgency, summary, body string) error {
			gotNotify = host + "|" + urgency + "|" + summary + "|" + body
			return nil
		},
	}
	sock := startTestServer(t, cfg)

	if err := sendRequest(sock, request{Op: "open", Host: "nixworker", URL: "https://example.com"}, nil); err != nil {
		t.Fatalf("open failed: %v", err)
	}
	if gotURL != "nixworker|https://example.com" {
		t.Fatalf("unexpected open: %q", gotURL)
	}

	payload := []byte("hello world")
	if err := sendRequest(sock, request{Op: "file", Host: "nixworker", Name: "hello.txt", Size: int64(len(payload))}, bytes.NewReader(payload)); err != nil {
		t.Fatalf("file failed: %v", err)
	}
	data, err := os.ReadFile(gotFile)
	if err != nil || string(data) != "hello world" {
		t.Fatalf("unexpected file content: %q (%v)", string(data), err)
	}
	info, err := os.Stat(gotFile)
	if err != nil || info.Mode().Perm() != 0o444 {
		t.Fatalf("expected 0444 permissions, got %v (%v)", info.Mode().Perm(), err)
	}

	if err := sendRequest(sock, request{Op: "notify", Host: "nixworker", Urgency: "low", Summary: "Done", Body: "ok"}, nil); err != nil {
		t.Fatalf("notify failed: %v", err)
	}
	if gotNotify != "nixworker|low|Done|ok" {
		t.Fatalf("unexpected notify: %q", gotNotify)
	}
}

func TestDeclinedFileIsDeleted(t *testing.T) {
	storage := filepath.Join(t.TempDir(), "store")
	cfg := serverConfig{
		confirmFile: true,
		storageDir:  storage,
		confirmOpen: func(host, name string, size int64) (bool, error) {
			return false, nil
		},
		openFile: func(path string) error {
			t.Fatal("openFile should not be called when declined")
			return nil
		},
	}
	sock := startTestServer(t, cfg)

	payload := []byte("secret")
	err := sendRequest(sock, request{Op: "file", Host: "nixworker", Name: "doc.txt", Size: int64(len(payload))}, bytes.NewReader(payload))
	if err == nil || !strings.Contains(err.Error(), "declined") {
		t.Fatalf("expected declined error, got %v", err)
	}
	entries, _ := os.ReadDir(storage)
	if len(entries) != 0 {
		t.Fatalf("expected storage cleaned up, found %d entries", len(entries))
	}
}

func TestPruneOldFiles(t *testing.T) {
	dir := t.TempDir()
	oldDir := filepath.Join(dir, "old")
	newDir := filepath.Join(dir, "new")
	_ = os.Mkdir(oldDir, 0o700)
	_ = os.Mkdir(newDir, 0o700)
	oldTime := time.Now().Add(-2 * time.Hour)
	_ = os.Chtimes(oldDir, oldTime, oldTime)

	pruneOldFiles(dir, time.Hour)

	if _, err := os.Stat(oldDir); !os.IsNotExist(err) {
		t.Fatalf("expected old dir pruned")
	}
	if _, err := os.Stat(newDir); err != nil {
		t.Fatalf("expected new dir kept: %v", err)
	}
}

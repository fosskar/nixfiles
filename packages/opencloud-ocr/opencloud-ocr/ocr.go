package main

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"strings"
)

// exit codes of ocrmypdf, see ocrmypdf.exceptions.ExitCode
const (
	exitInputFile      = 2
	exitAlreadyDoneOCR = 6
	exitEncryptedPDF   = 8

	ocrJobs       = "2"
	scanChunkSize = 64 * 1024
)

var ocrmypdfMarker = []byte("OCRmyPDF")

// Runs ocrmypdf (skipping PDFs with text); buffers only the tail to avoid ghostscript log floods.
func ocr(ctx context.Context, languages, src, dst string) (skip string, err error) {
	cmd := exec.CommandContext(ctx, "ocrmypdf", "--output-type", "pdfa", "--tagged-pdf-mode", "ignore", "--jobs", ocrJobs, "--language", languages, src, dst)
	out := &tail{max: 4096}
	cmd.Stdout = out
	cmd.Stderr = out
	err = cmd.Run()
	var exitErr *exec.ExitError
	if !errors.As(err, &exitErr) {
		return "", err
	}
	switch exitErr.ExitCode() {
	case exitAlreadyDoneOCR:
		return "already has text", nil
	case exitEncryptedPDF:
		return "encrypted", nil
	case exitInputFile:
		return "unreadable pdf", nil
	}
	return "", fmt.Errorf("ocrmypdf exited with %d: %s", exitErr.ExitCode(), out.lastLine())
}

type tail struct {
	buf []byte
	max int
}

func (t *tail) Write(p []byte) (int, error) {
	t.buf = append(t.buf, p...)
	if len(t.buf) > t.max {
		t.buf = t.buf[len(t.buf)-t.max:]
	}
	return len(p), nil
}

func (t *tail) lastLine() string {
	s := strings.TrimSpace(string(t.buf))
	return s[strings.LastIndexByte(s, '\n')+1:]
}

// Detect prior OCRmyPDF output so textless scans are not re-uploaded on every backfill.
func processedByOCRmyPDF(path string) (bool, error) {
	f, err := os.Open(path)
	if err != nil {
		return false, err
	}
	defer f.Close()
	return containsMarker(f, ocrmypdfMarker, scanChunkSize)
}

func containsMarker(r io.Reader, marker []byte, chunkSize int) (bool, error) {
	overlap := len(marker) - 1
	buf := make([]byte, overlap+chunkSize)
	carry := 0
	for {
		n, err := r.Read(buf[carry:])
		if n > 0 {
			window := buf[:carry+n]
			if bytes.Contains(window, marker) {
				return true, nil
			}
			if len(window) > overlap {
				copy(buf, window[len(window)-overlap:])
				carry = overlap
			} else {
				carry = len(window)
			}
		}
		if errors.Is(err, io.EOF) {
			return false, nil
		}
		if err != nil {
			return false, err
		}
	}
}

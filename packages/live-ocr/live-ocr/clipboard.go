package main

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

func copyToClipboard(text string) error {
	cmd := exec.Command("wl-copy")
	cmd.Stdin = strings.NewReader(text)
	if err := cmd.Run(); err != nil {
		return fmt.Errorf("wl-copy failed: %w", err)
	}
	return nil
}

func notify(title, body string) {
	iconPath := findIcon()
	args := []string{}
	if iconPath != "" {
		args = append(args, "-i", iconPath)
	}
	args = append(args, "--", title, body)
	cmd := exec.Command("notify-send", args...)
	_ = cmd.Run()
}

func findIcon() string {
	exe, err := os.Executable()
	if err != nil {
		return ""
	}
	// Resolve wrapper symlinks so storeDir points to the package root.
	exe, err = filepath.EvalSymlinks(exe)
	if err != nil {
		return ""
	}
	storeDir := filepath.Dir(filepath.Dir(exe))
	icon := filepath.Join(storeDir, "share", "icons", "hicolor", "scalable", "apps", "live-ocr.svg")
	if _, err := os.Stat(icon); err == nil {
		return icon
	}
	return ""
}

func wordsToString(words []Word) string {
	parts := make([]string, len(words))
	for i, w := range words {
		parts[i] = w.Text
	}
	return strings.Join(parts, " ")
}

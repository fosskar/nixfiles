package main

import (
	"flag"
	"fmt"
	"os"
)

func main() {
	fullscreen := flag.Bool("fullscreen", false, "capture full screen instead of region")
	window := flag.Bool("window", false, "capture focused window")
	output := flag.String("output", "", "capture a specific output/monitor")
	flag.Parse()

	var imgPath string
	if flag.NArg() > 0 {
		imgPath = flag.Arg(0)
	}

	var imgData []byte
	var err error

	if imgPath == "-" {
		imgData, err = os.ReadFile("/dev/stdin")
		if err != nil {
			fmt.Fprintf(os.Stderr, "error reading stdin: %v\n", err)
			os.Exit(1)
		}
	} else if imgPath != "" {
		imgData, err = os.ReadFile(imgPath)
		if err != nil {
			fmt.Fprintf(os.Stderr, "error reading file: %v\n", err)
			os.Exit(1)
		}
	} else {
		imgData, err = screenshot(!*fullscreen && !*window && *output == "", *window, *output)
		if err != nil {
			fmt.Fprintf(os.Stderr, "error taking screenshot: %v\n", err)
			os.Exit(1)
		}
	}

	words, err := runOCR(imgData)
	if err != nil {
		fmt.Fprintf(os.Stderr, "error running OCR: %v\n", err)
		os.Exit(1)
	}

	if len(words) == 0 {
		notify("live-ocr", "no text detected")
		os.Exit(0)
	}

	allText := wordsToString(words)
	if copyErr := copyToClipboard(allText); copyErr != nil {
		fmt.Fprintf(os.Stderr, "auto-copy failed: %v\n", copyErr)
	} else {
		notify("live-ocr", fmt.Sprintf("copied %d words to clipboard", len(words)))
	}

	err = showOverlay(imgData, words)
	if err != nil {
		fmt.Fprintf(os.Stderr, "error showing overlay: %v\n", err)
		os.Exit(1)
	}
}

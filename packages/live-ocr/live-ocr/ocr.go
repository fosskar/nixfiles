package main

import (
	"fmt"

	"github.com/otiai10/gosseract/v2"
)

// Word represents a detected word with its bounding box
type Word struct {
	Text       string
	X, Y, W, H int
	Confidence float64
}

// runOCR performs OCR on image data and returns detected words with bounding boxes
func runOCR(imgData []byte) ([]Word, error) {
	client := gosseract.NewClient()
	defer client.Close()

	if err := client.SetImageFromBytes(imgData); err != nil {
		return nil, fmt.Errorf("setting OCR image: %w", err)
	}
	// get word-level bounding boxes
	boxes, err := client.GetBoundingBoxes(gosseract.RIL_WORD)
	if err != nil {
		return nil, fmt.Errorf("OCR bounding boxes: %w", err)
	}

	var words []Word
	for _, box := range boxes {
		if box.Word == "" {
			continue
		}
		w := Word{
			Text:       box.Word,
			X:          box.Box.Min.X,
			Y:          box.Box.Min.Y,
			W:          box.Box.Max.X - box.Box.Min.X,
			H:          box.Box.Max.Y - box.Box.Min.Y,
			Confidence: float64(box.Confidence),
		}
		words = append(words, w)
	}

	return words, nil
}

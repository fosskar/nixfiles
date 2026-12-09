package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"path"
	"strings"

	gateway "github.com/cs3org/go-cs3apis/cs3/gateway/v1beta1"
	rpc "github.com/cs3org/go-cs3apis/cs3/rpc/v1beta1"
	provider "github.com/cs3org/go-cs3apis/cs3/storage/provider/v1beta1"
	types "github.com/cs3org/go-cs3apis/cs3/types/v1beta1"
)

// List all PDFs upfront so the listing token cannot expire during OCR.
func backfill(ctx context.Context, p *processor) error {
	listCtx, _, err := p.authenticate(ctx)
	if err != nil {
		return err
	}
	// Gateway maps filters by type, so query each space type separately.
	var spaces []*provider.StorageSpace
	for _, spaceType := range []string{"personal", "project"} {
		res, err := p.gwc.ListStorageSpaces(listCtx, &provider.ListStorageSpacesRequest{
			Opaque: &types.Opaque{Map: map[string]*types.OpaqueEntry{
				"unrestricted": {Decoder: "plain", Value: []byte("true")},
			}},
			Filters: []*provider.ListStorageSpacesRequest_Filter{
				{Type: provider.ListStorageSpacesRequest_Filter_TYPE_SPACE_TYPE, Term: &provider.ListStorageSpacesRequest_Filter_SpaceType{SpaceType: spaceType}},
			},
		})
		if err != nil {
			return fmt.Errorf("list %s spaces: %w", spaceType, err)
		}
		if res.GetStatus().GetCode() != rpc.Code_CODE_OK {
			return fmt.Errorf("list %s spaces: %s %s", spaceType, res.GetStatus().GetCode(), res.GetStatus().GetMessage())
		}
		spaces = append(spaces, res.GetStorageSpaces()...)
	}

	type job struct {
		space string
		ev    *uploadReady
	}
	var jobs []job
	failed, unprocessable := 0, 0
	for _, space := range spaces {
		err := walk(listCtx, p.gwc, space.GetRoot(), func(info *provider.ResourceInfo) {
			name := path.Base(info.GetPath())
			if strings.EqualFold(path.Ext(name), ".pdf") {
				jobs = append(jobs, job{space.GetName(), &uploadReady{Filename: name, FileRef: &provider.Reference{ResourceId: info.GetId(), Path: "."}}})
			}
		})
		if err != nil {
			failed++
			slog.Error("listing space", "space", space.GetName(), "error", err)
		}
	}
	slog.Info("backfill listed", "spaces", len(spaces), "pdfs", len(jobs))

	for i, j := range jobs {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		log := slog.With("space", j.space, "file", j.ev.Filename, "n", fmt.Sprintf("%d/%d", i+1, len(jobs)))
		var permanent permanentError
		err := p.process(ctx, j.ev, log)
		switch {
		case err == nil:
		case errors.As(err, &permanent):
			unprocessable++
			log.Warn("cannot process", "error", err)
		default:
			failed++
			log.Error("failed", "error", err)
		}
	}
	slog.Info("backfill done", "pdfs", len(jobs), "unprocessable", unprocessable, "failed", failed)
	if failed > 0 {
		return fmt.Errorf("%d failures", failed)
	}
	return nil
}

func walk(ctx context.Context, gwc gateway.GatewayAPIClient, root *provider.ResourceId, fn func(*provider.ResourceInfo)) error {
	dirs := []*provider.ResourceId{root}
	for len(dirs) > 0 {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		dir := dirs[len(dirs)-1]
		dirs = dirs[:len(dirs)-1]
		res, err := gwc.ListContainer(ctx, &provider.ListContainerRequest{Ref: &provider.Reference{ResourceId: dir, Path: "."}})
		if err != nil {
			return fmt.Errorf("list container: %w", err)
		}
		if res.GetStatus().GetCode() != rpc.Code_CODE_OK {
			return fmt.Errorf("list container: %s %s", res.GetStatus().GetCode(), res.GetStatus().GetMessage())
		}
		for _, info := range res.GetInfos() {
			switch info.GetType() {
			case provider.ResourceType_RESOURCE_TYPE_CONTAINER:
				dirs = append(dirs, info.GetId())
			case provider.ResourceType_RESOURCE_TYPE_FILE:
				fn(info)
			}
		}
	}
	return nil
}

//go:build failpoint

package writeback

import (
	"context"
	"testing"
	"time"

	"github.com/pingcap/failpoint"

	"github.com/Stevepyl/agent-drive/internal/testbackend"
)

func TestPartialWriteDuringShadowCleanup(t *testing.T) {
	ctx, cancel := context.WithTimeout(t.Context(), 10*time.Second)
	defer cancel()
	b := testbackend.NewBackend()
	ch, wb := newStagedStack(t, PolicyWriteBack, b)
	uploaded := make(chan struct{})
	cleanup := make(chan struct{})
	wb.SetCommitSeeder(func(_ string, data []byte, _ int64) {
		if string(data) == "abc" {
			close(uploaded)
			select {
			case <-cleanup:
			case <-ctx.Done():
			}
		}
	})

	const path = "/repeat.txt"
	first := open(t, ch, path)
	if err := first.Write(ctx, 0, []byte("abc")); err != nil {
		t.Fatal(err)
	}
	if err := first.Release(ctx); err != nil {
		t.Fatal(err)
	}
	select {
	case <-uploaded:
	case <-ctx.Done():
		t.Fatal("first save did not reach commit cleanup")
	}

	const point = "github.com/Stevepyl/agent-drive/pkg/extensions/writeback/beforePendingShadowRead"
	if err := failpoint.EnableCall(point, func() {
		close(cleanup)
		if err := wb.queue.WaitIdle(ctx); err != nil {
			t.Fatal(err)
		}
	}); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = failpoint.Disable(point) })

	second := open(t, ch, path)
	if err := second.Write(ctx, 1, []byte("X")); err != nil {
		t.Fatal(err)
	}
	select {
	case <-cleanup:
	default:
		t.Fatal("second write did not reach the pending shadow read")
	}
	if err := second.Release(ctx); err != nil {
		t.Fatal(err)
	}
	if err := wb.Drain(ctx); err != nil {
		t.Fatal(err)
	}
	if n, ok := b.Node(path); !ok || string(n.Data) != "aXc" {
		t.Fatalf("remote content = %q, want aXc", n.Data)
	}
}

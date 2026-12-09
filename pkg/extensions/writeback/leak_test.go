package writeback

import (
	"context"
	"testing"

	"go.uber.org/goleak"
)

// The ignored goroutines are started by dependency init functions and live
// for the whole process.
func TestMain(m *testing.M) {
	goleak.VerifyTestMain(m,
		goleak.IgnoreAnyFunction("github.com/juicedata/juicefs/pkg/utils.init.0.func2"),
		goleak.IgnoreAnyFunction("github.com/viki-org/dnscache.(*Resolver).autoRefresh"),
	)
}

// newWriteback is New with the instance stopped when the test ends.
func newWriteback(t *testing.T, opts Options) (*Writeback, error) {
	t.Helper()
	wb, err := New(opts)
	if err != nil {
		return nil, err
	}
	t.Cleanup(func() {
		if err := wb.Stop(context.Background()); err != nil {
			t.Error(err)
		}
	})
	return wb, nil
}

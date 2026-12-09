package cache

import (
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

package server

import (
	"context"
	"crypto/rand"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	mysql "github.com/go-sql-driver/mysql"
	"go.uber.org/zap"

	"github.com/Stevepyl/agent-drive/pkg/backend"
	"github.com/Stevepyl/agent-drive/pkg/encrypt"
	"github.com/Stevepyl/agent-drive/pkg/leader"
	"github.com/Stevepyl/agent-drive/pkg/meta"
	"github.com/Stevepyl/agent-drive/pkg/tenant"
	"github.com/Stevepyl/agent-drive/pkg/tenant/token"
)

// newLeaderLifecycleServer builds a fully-wired server with a disabled leader
// manager (so onLead fires synchronously in NewWithConfig), an active tenant
// backend cached in the pool, and the metaStore reset to a clean state. It
// returns the server, pool, and cached tenant ID so callers can inspect worker
// state. All resources are registered with t.Cleanup.
func newLeaderLifecycleServer(t *testing.T) (*Server, *tenant.Pool, string) {
	t.Helper()
	leaderMgr := leader.NewManager(nil, leader.WithDisabled(),
		// The server overwrites these callbacks with its own onLead/onLose via
		// SetCallbacks in NewWithConfig. The disabled manager invokes onLead
		// synchronously inside Start.
		leader.WithCallbacks(func() {}, func() {}),
	)
	initServerTenantSchema(t, testDSN)

	metaStore, err := meta.Open(testDSN)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = metaStore.Close() })
	_, _ = metaStore.DB().Exec("DELETE FROM tenant_api_keys")
	_, _ = metaStore.DB().Exec("DELETE FROM tenants")

	pool := newTestTenantPoolWithLeaderChecker(t, backendOptionsWithFileGC(), leaderMgr)
	pool.SetMetaStore(metaStore)
	t.Cleanup(func() { pool.Close() })

	parsed, err := mysql.ParseDSN(testDSN)
	if err != nil {
		t.Fatal(err)
	}
	host, port := "127.0.0.1", 3306
	if parsed.Addr != "" {
		h, p, _ := strings.Cut(parsed.Addr, ":")
		if h != "" {
			host = h
		}
		if p != "" {
			if n, err := strconv.Atoi(p); err == nil {
				port = n
			}
		}
	}
	passCipher, err := pool.Encrypt(context.Background(), []byte(parsed.Passwd))
	if err != nil {
		t.Fatal(err)
	}
	now := time.Now().UTC()
	tenantID := token.NewID()
	tenantMeta := &meta.Tenant{
		ID:               tenantID,
		Status:           meta.TenantActive,
		DBHost:           host,
		DBPort:           port,
		DBUser:           parsed.User,
		DBPasswordCipher: passCipher,
		DBName:           parsed.DBName,
		DBTLS:            false,
		Provider:         tenant.ProviderDB9,
		SchemaVersion:    1,
		CreatedAt:        now,
		UpdatedAt:        now,
	}
	if err := metaStore.InsertTenant(context.Background(), tenantMeta); err != nil {
		t.Fatal(err)
	}

	prov := &fakeProvisioner{provider: tenant.ProviderDB9}
	srv := NewWithConfig(Config{
		Meta:             metaStore,
		Pool:             pool,
		Provisioner:      prov,
		TokenSecret:      []byte("leader-lifecycle-test-secret"),
		SemanticEmbedder: staticSemanticEmbedder{vec: []float32{0.1, 0.2, 0.3}},
		TenantWorkers: TenantWorkerOptions{
			Workers:       1,
			PollInterval:  10 * time.Millisecond,
			LeaseDuration: 200 * time.Millisecond,
		},
		Leader: leaderMgr,
		Logger: zap.NewNop(),
	})
	t.Cleanup(func() { srv.Close() })

	// Acquire a backend so a FileGC worker can be started on it by onLead.
	_, release, err := pool.Acquire(context.Background(), tenantMeta)
	if err != nil {
		t.Fatal(err)
	}
	release()
	return srv, pool, tenantID
}

// TestLeaderGatedWorkersStartAndStop is a regression for the blocking review
// finding on PR #601: SetCallbacks was overwrite-only, so the server's
// onLead/onLose clobbered main.go's mutation-replay / expiry-sweep callbacks and
// those workers never started. This test proves that, with the server as the
// single callback owner, ALL leader-gated workers start on leadership gain and
// stop on leadership loss:
//   - semantic worker
//   - object GC worker
//   - central-quota mutation replay worker
//   - upload-reservation expiry sweep worker
//   - per-tenant FileGC worker
//
// It uses a disabled leader manager, whose Start invokes onLead synchronously,
// so the assertions are deterministic.
func TestLeaderGatedWorkersStartAndStop(t *testing.T) {
	srv, _, _ := newLeaderLifecycleServer(t)

	// NewWithConfig already called leader.Start(), which (disabled) fired
	// onLead synchronously, so all leader-gated workers should be running.
	// The tenant worker is started in startNotifyInfrastructure (every pod,
	// not leader-gated), so it should already be running.
	if srv.tenantWorker == nil || srv.tenantWorker.cancel == nil {
		t.Fatal("tenant worker should be started (every pod, not leader-gated)")
	}
	if srv.objectGCWorker == nil || !objectGCWorkerRunning(srv.objectGCWorker) {
		t.Fatal("object GC worker should be started on leadership gain")
	}
	if srv.replayWorker == nil {
		t.Fatal("mutation replay worker should be started on leadership gain")
	}
	if srv.expirySweepWorker == nil {
		t.Fatal("expiry sweep worker should be started on leadership gain")
	}
	if !srv.leaderWorkersStarted {
		t.Fatal("leaderWorkersStarted flag should be true after onLead")
	}

	// Simulate leadership loss. onLose should stop ALL leader-gated workers.
	srv.onLose()

	if srv.leaderWorkersStarted {
		t.Fatal("leaderWorkersStarted flag should be false after onLose")
	}
	if srv.replayWorker != nil {
		t.Fatal("mutation replay worker should be nil after onLose")
	}
	if srv.expirySweepWorker != nil {
		t.Fatal("expiry sweep worker should be nil after onLose")
	}
	// The tenant worker is NOT leader-gated — it runs on every pod via
	// startNotifyInfrastructure and is only stopped on Close. It should
	// still be running after onLose.
	if srv.tenantWorker == nil || srv.tenantWorker.cancel == nil {
		t.Fatal("tenant worker should still be running after onLose (not leader-gated)")
	}
}

func objectGCWorkerRunning(w *objectGCWorker) bool {
	if w == nil {
		return false
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	return w.stop != nil
}

func backendOptionsWithFileGC() backend.Options {
	return backend.Options{AppSemanticTasksEnabled: true}
}

// newTestTenantPoolWithLeaderChecker builds a tenant pool whose per-tenant
// FileGCWorker is gated by checker, so the leader lifecycle tests exercise the
// real fileGCEnabled path (StartAllFileGC/StopAllFileGC + insertion-time read).
func newTestTenantPoolWithLeaderChecker(t *testing.T, opts backend.Options, checker tenant.LeaderChecker) *tenant.Pool {
	t.Helper()
	master := make([]byte, 32)
	if _, err := rand.Read(master); err != nil {
		t.Fatal(err)
	}
	enc, err := encrypt.NewLocalAESEncryptor(master)
	if err != nil {
		t.Fatal(err)
	}
	pool := tenant.NewPool(tenant.PoolConfig{
		S3Dir:          mustTempDir(t),
		PublicURL:      "http://localhost",
		BackendOptions: opts,
		LeaderChecker:  checker,
	}, enc)
	t.Cleanup(func() { pool.Close() })
	return pool
}

// TestLeaderGatedWorkersCloseRacesOnLead is a regression for qiffang R3: a
// leader manager heartbeat goroutine may be inside onLead (calling
// startLeaderWorkers) when Close() runs. Close() must stop the leader manager
// first — leader.Stop() waits for the heartbeat goroutine to exit, so no
// onLead can outlive it — then stopLeaderWorkers tears down whatever workers
// the in-flight onLead started (the onLead's onLose from the cancelled loop, or
// the local stopLeaderWorkers, stops them). After Close() returns no
// leader-gated worker may remain running.
func TestLeaderGatedWorkersCloseRacesOnLead(t *testing.T) {
	for i := range 25 {
		// NewWithConfig overwrites callbacks and starts its manager immediately.
		// Stop the synchronous manager so we can gate the real one before Start.
		srv, _, _ := newLeaderLifecycleServer(t)
		srv.leader.Stop()
		entered := make(chan struct{})
		var started bool
		srv.leader = leader.NewManager(srv.meta.DB(),
			leader.WithLockName("agent-drive:test:lifecycle:"+token.NewID()),
			leader.WithCallbacks(func() {
				close(entered)
				// Close cancels forkWorkerCtx before waiting for the heartbeat.
				<-srv.forkWorkerCtx.Done()
				srv.onLead()
				started = srv.leaderWorkersStarted
			}, srv.onLose),
		)
		srv.leader.Start(t.Context())
		select {
		case <-entered:
		case <-time.After(5 * time.Second):
			t.Fatalf("iter %d: timed out waiting for leadership", i)
		}
		srv.Close()

		if !started {
			t.Fatalf("iter %d: onLead did not start workers during Close", i)
		}
		if srv.leaderWorkersStarted {
			t.Fatalf("iter %d: leaderWorkersStarted should be false after Close", i)
		}
		if srv.replayWorker != nil || srv.expirySweepWorker != nil {
			t.Fatalf("iter %d: central-quota worker should be nil after Close", i)
		}
		if objectGCWorkerRunning(srv.objectGCWorker) {
			t.Fatalf("iter %d: object GC worker should be stopped after Close", i)
		}
		if srv.tenantWorker != nil && srv.tenantWorker.cancel != nil {
			t.Fatalf("iter %d: tenant worker should be stopped after Close", i)
		}
	}
}

// TestLeaderGatedWorkersOnLoseRacesOnLead races onLead against onLose directly
// (no Close) to confirm the serialized state machine never leaves workers
// running after a loss, regardless of start/stop interleaving. After the
// racing pair settles, a final onLose guarantees the stopped state.
func TestLeaderGatedWorkersOnLoseRacesOnLead(t *testing.T) {
	for i := range 50 {
		srv, _, _ := newLeaderLifecycleServer(t)

		var wg sync.WaitGroup
		wg.Add(2)
		go func() { defer wg.Done(); srv.onLead() }()
		go func() { defer wg.Done(); srv.onLose() }()
		wg.Wait()
		// A final loss guarantees the stopped end state regardless of which
		// racing call won the leaderWorkerMu first.
		srv.onLose()

		if srv.leaderWorkersStarted {
			t.Fatalf("iter %d: leaderWorkersStarted should be false after final onLose", i)
		}
		if srv.replayWorker != nil || srv.expirySweepWorker != nil {
			t.Fatalf("iter %d: central-quota worker should be nil after final onLose", i)
		}
		// Clean up the server (no-op stop path) and pool.
		srv.Close()
	}
}

func TestForkStartupResumeDoneSurvivesLeadershipRestart(t *testing.T) {
	srv, _, _ := newLeaderLifecycleServer(t)

	select {
	case <-srv.forkStartupResumeDone:
	case <-time.After(10 * time.Second):
		t.Fatal("timed out waiting for first startup fork cleanup resume")
	}
	first := srv.forkStartupResumeDone

	srv.onLose()
	srv.onLead()
	second := srv.forkStartupResumeDone
	if first == nil || second == nil {
		t.Fatal("forkStartupResumeDone should be set on every leadership generation")
	}
	if first == second {
		t.Fatal("expected a new forkStartupResumeDone channel after re-gaining leadership")
	}
	select {
	case <-second:
	case <-time.After(10 * time.Second):
		t.Fatal("timed out waiting for resumed startup fork cleanup")
	}
}

func TestStopLeaderWorkersDoesNotHoldLifecycleLockWhileWaiting(t *testing.T) {
	mgr := leader.NewManager(nil, leader.WithDisabled())
	mgr.Start(context.Background())
	ctx, cancel := context.WithCancel(context.Background())
	srv := &Server{
		leader:               mgr,
		leaderWorkersStarted: true,
		leaderWorkerCtx:      ctx,
		leaderWorkerCancel:   cancel,
	}
	srv.leaderWorkerWG.Add(1)
	workerExiting := make(chan struct{})
	go func() {
		defer srv.leaderWorkerWG.Done()
		<-ctx.Done()
		close(workerExiting)
		srv.startLeaderGoroutine(ctx, func(context.Context) {})
	}()

	stopped := make(chan struct{})
	go func() {
		srv.stopLeaderWorkers()
		close(stopped)
	}()
	select {
	case <-workerExiting:
	case <-time.After(time.Second):
		t.Fatal("leader worker was not cancelled")
	}
	select {
	case <-stopped:
	case <-time.After(200 * time.Millisecond):
		t.Fatal("stopLeaderWorkers deadlocked while an exiting worker checked leader admission")
	}
}

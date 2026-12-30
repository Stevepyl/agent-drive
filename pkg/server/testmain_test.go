package server

import (
	"context"
	"log"
	"os"
	"testing"

	"github.com/Stevepyl/agent-drive/internal/testtidb"
)

var testDSN string

func TestMain(m *testing.M) {
	_ = os.Setenv("AGENT_DRIVE_META_DB_MAX_OPEN_CONNS", "8")
	_ = os.Setenv("AGENT_DRIVE_META_DB_MAX_IDLE_CONNS", "1")
	_ = os.Setenv("AGENT_DRIVE_USER_DB_MAX_OPEN_CONNS", "2")
	_ = os.Setenv("AGENT_DRIVE_USER_DB_MAX_IDLE_CONNS", "1")
	_ = os.Setenv("AGENT_DRIVE_USER_SCHEMA_DB_MAX_OPEN_CONNS", "4")
	_ = os.Setenv("AGENT_DRIVE_USER_SCHEMA_DB_MAX_IDLE_CONNS", "1")

	inst, err := testtidb.Start(context.Background())
	if err != nil {
		log.Fatalf("setup tidb test instance: %v", err)
	}
	testDSN = inst.DSN

	code := m.Run()
	if err := inst.Close(context.Background()); err != nil {
		log.Printf("teardown tidb test instance: %v", err)
	}
	os.Exit(code)
}

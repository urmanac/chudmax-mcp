package main

import (
	"flag"
	"testing"
)

// TestCoreFlagsParse is the regression test for the bug Fable's review found
// (T-0037 phase 4b): coreFlags used to dereference the flag value pointers
// before fs.Parse ran, so --retries/--keep/--max-download-bytes/
// --max-untar-bytes were all silent no-ops. Parsing must happen first.
func TestCoreFlagsParse(t *testing.T) {
	fs := flag.NewFlagSet("fetch", flag.ContinueOnError)
	o, tls := coreFlags(fs, []string{
		"--retries", "5", "--keep", "2",
		"--max-download-bytes", "1234", "--max-untar-bytes", "5678",
	})
	if o.Retries != 5 || o.Keep != 2 || o.MaxDownloadSz != 1234 || o.MaxUntarSz != 5678 {
		t.Fatalf("parsed flags did not reach CoreOpts: %+v", o)
	}
	if tls.Enabled || tls.Socket != "" || tls.ServerID != "" {
		t.Fatalf("mTLS flags should default off: %+v", tls)
	}
}

func TestCoreFlagsDefaults(t *testing.T) {
	fs := flag.NewFlagSet("fetch", flag.ContinueOnError)
	o, tls := coreFlags(fs, nil)
	if o.Retries != defaultRetries || o.Keep != defaultKeep ||
		o.MaxDownloadSz != defaultMaxDownloadSz || o.MaxUntarSz != defaultMaxUntarSz {
		t.Fatalf("defaults did not survive the parse: %+v", o)
	}
	if tls.Enabled {
		t.Fatalf("mTLS should be off by default: %+v", tls)
	}
}

// TestCoreFlagsMTLS locks the phase-17 mTLS flags: parsed like every other
// tunable (values read only after Parse), and the socket falls back to the
// standard SPIRE agent path.
func TestCoreFlagsMTLS(t *testing.T) {
	fs := flag.NewFlagSet("watch", flag.ContinueOnError)
	_, tls := coreFlags(fs, []string{"--mtls", "--spiffe-server-id", "spiffe://td/ns/ns/sa/name"})
	if !tls.Enabled || tls.ServerID != "spiffe://td/ns/ns/sa/name" || tls.Socket != "" {
		t.Fatalf("mTLS flags did not survive the parse: %+v", tls)
	}
	if got := resolveSocket(""); got != defaultSPIFFESocket {
		t.Fatalf("socket fallback = %q", got)
	}
	t.Setenv("SPIFFE_ENDPOINT_SOCKET", "unix:///custom.sock")
	if got := resolveSocket(""); got != "unix:///custom.sock" {
		t.Fatalf("socket env fallback = %q", got)
	}
	if got := resolveSocket("unix:///explicit.sock"); got != "unix:///explicit.sock" {
		t.Fatalf("explicit socket = %q", got)
	}
}

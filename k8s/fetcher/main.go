// fetcher is chudmax's artifact sidecar (T-0037 phase 2): the only new code in
// the k8s plan, and it is not git code. Flux (source-controller) fetches and
// packs the repo; fetcher consumes what Flux serves. It takes an artifact URL
// and digest, verifies, unpacks beside the previous copy, and swaps a symlink
// so a reader never sees half a tree.
//
// Two modes:
//
//	fetch  --url URL --digest sha256:... --root DIR
//	       one-shot: download, verify, unpack, swap. What CI proves.
//	watch  --namespace NS --name NAME --root DIR
//	       pod mode: read the one ExternalArtifact this sidecar is allowed to
//	       read (namespaced Role: get, watch) at startup — which covers a
//	       missed event after a restart — then watch it and repeat the core
//	       on every artifact change, re-checking every --resync. An artifact
//	       that does not exist yet is waited for, not fatal (T-0037 4b).
package main

import (
	"context"
	"flag"
	"fmt"
	"log"
	"os"
	"time"

	"sigs.k8s.io/controller-runtime/pkg/client"
)

const (
	defaultRetries       = 3
	defaultKeep          = 3
	defaultMaxDownloadSz = 100 << 20 // 100 MiB tarball
	defaultMaxUntarSz    = 200 << 20 // 200 MiB unpacked
	defaultResync        = time.Minute
)

func main() {
	log.SetPrefix("fetcher: ")
	if len(os.Args) < 2 {
		usage()
		os.Exit(2)
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	switch os.Args[1] {
	case "fetch":
		fs := flag.NewFlagSet("fetch", flag.ExitOnError)
		url := fs.String("url", "", "artifact URL (required)")
		dgst := fs.String("digest", "", "artifact digest, sha256:<hex> (required)")
		root := fs.String("root", "", "volume root for revisions/ and current (required)")
		o, tlsSpec := coreFlags(fs, os.Args[2:])
		must(*url != "", "--url is required")
		must(*dgst != "", "--digest is required")
		must(*root != "", "--root is required")
		tlsFn, closeTLS, err := setupTLS(ctx, tlsSpec)
		exitOn(err)
		defer closeTLS()
		o.TLS = tlsFn
		o.Source = "flag"
		swapped, err := FetchAndSwap(ctx, *url, *dgst, *root, o)
		exitOn(err)
		log.Printf("fetch: digest=%s swapped=%v", shortDigest(*dgst), swapped)

	case "watch":
		fs := flag.NewFlagSet("watch", flag.ExitOnError)
		ns := fs.String("namespace", "", "namespace of the one ExternalArtifact (required)")
		name := fs.String("name", "", "name of the one ExternalArtifact (required)")
		root := fs.String("root", "", "volume root for revisions/ and current (required)")
		resync := fs.Duration("resync", defaultResync, "re-read the ExternalArtifact this often as a fallback")
		o, tlsSpec := coreFlags(fs, os.Args[2:])
		must(*ns != "", "--namespace is required")
		must(*name != "", "--name is required")
		must(*root != "", "--root is required")
		tlsFn, closeTLS, err := setupTLS(ctx, tlsSpec)
		exitOn(err)
		defer closeTLS()
		o.TLS = tlsFn
		c, scheme, err := newClient()
		exitOn(err)
		log.Printf("watch: externalartifact %s/%s root=%s resync=%s", *ns, *name, *root, *resync)
		opts := []client.ListOption{client.InNamespace(*ns), client.MatchingFields{"metadata.name": *name}}
		exitOn(runWatch(ctx, c, scheme, *ns, *name, *root, o, *resync, opts...))

	default:
		usage()
		os.Exit(2)
	}
}

// coreFlags registers the tunables shared by both modes, parses args, and only
// then reads the values into CoreOpts. Reading them before Parse made every
// tunable a silent no-op (Fable's review, T-0037 phase 4b); the regression
// test in main_test.go keeps that order locked. The SPIFFE mTLS tunables
// (T-0037 phase 17) come back as a TLSSpec; main resolves it into CoreOpts.TLS
// after Parse (the Workload API source needs a context).
func coreFlags(fs *flag.FlagSet, args []string) (CoreOpts, TLSSpec) {
	retries := fs.Int("retries", defaultRetries, "download retries")
	keep := fs.Int("keep", defaultKeep, "revision dirs to keep")
	maxDownloadSz := fs.Int("max-download-bytes", defaultMaxDownloadSz, "tarball size cap")
	maxUntarSz := fs.Int("max-untar-bytes", defaultMaxUntarSz, "unpacked size cap")
	mtls := fs.Bool("mtls", false, "authenticate the artifact fetch with SPIFFE mTLS (RFC-0014); the URL upgrades to https in memory")
	socket := fs.String("spiffe-socket", "", "the SPIFFE Workload API socket (default: $SPIFFE_ENDPOINT_SOCKET, else "+defaultSPIFFESocket+")")
	serverID := fs.String("spiffe-server-id", "", "the authorized server SPIFFE ID (exact, or a prefix ending in '/') — required with --mtls")
	fs.Parse(args)
	return CoreOpts{
		Retries:       *retries,
		Keep:          *keep,
		MaxDownloadSz: *maxDownloadSz,
		MaxUntarSz:    *maxUntarSz,
	}, TLSSpec{Enabled: *mtls, Socket: *socket, ServerID: *serverID}
}

// The --mtls/--spiffe-socket/--spiffe-server-id flags are shared (T-0037
// phase 17).
func usage() {
	fmt.Fprint(os.Stderr, "usage: fetcher fetch --url URL --digest sha256:... --root DIR [--mtls --spiffe-server-id ID]\n"+
		"       fetcher watch --namespace NS --name NAME --root DIR [--mtls --spiffe-server-id ID]\n")
}

func must(ok bool, msg string) {
	if !ok {
		fmt.Fprintln(os.Stderr, "fetcher:", msg)
		os.Exit(2)
	}
}

func exitOn(err error) {
	if err != nil {
		log.Fatal(err)
	}
}

func shortDigest(dgst string) string {
	if len(dgst) > 19 {
		return dgst[:19] + "…"
	}
	return dgst
}

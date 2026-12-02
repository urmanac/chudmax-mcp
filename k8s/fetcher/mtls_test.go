package main

// mtls_test.go proves the phase-17 mTLS pieces without a SPIRE:
//
//   - the pure TLS assembly (clientTLSConfig) against a real TLS server: the
//     authorized client fetches; a client with no certificate and a client
//     with a valid-but-unauthorized SVID are refused at the handshake (the
//     server side here mimics source-watcher's RFC-0014 gate);
//   - the client's own server-ID authorization: a server presenting an
//     unauthorized SPIFFE ID is refused by our config;
//   - the in-memory URL rewrite (http→https, port and path kept);
//   - the whole path through FetchAndSwap against an https server: rewrite +
//     SVID presentation + digest verification in one go.

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"fmt"
	"math/big"
	"net/http"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

const (
	tdServerID  = "spiffe://td/ns/flux-system/sa/source-watcher"
	tdClientID  = "spiffe://td/ns/chudmax-releases/sa/chudmax-mcp-chudmax-mcp"
	tdImpostor  = "spiffe://td/ns/other/sa/impostor"
	tdOtherRoot = "spiffe://other-td/ns/x/sa/y"
)

func TestIDAuthorized(t *testing.T) {
	cases := []struct {
		id, authorized string
		want           bool
	}{
		{tdServerID, tdServerID, true},
		{"spiffe://td/ns/flux-system/sa/whatever/", "spiffe://td/ns/flux-system/sa/", true},
		{tdServerID, "spiffe://td/ns/flux-system/sa/", true}, // prefix match on a full ID
		{tdImpostor, tdServerID, false},
		{tdOtherRoot, tdServerID, false},
		{tdOtherRoot, "spiffe://other-td/", true}, // trust-domain-wide prefix
		{tdServerID, "", false},
		{"", tdServerID, false},
	}
	for _, c := range cases {
		if got := idAuthorized(c.id, c.authorized); got != c.want {
			t.Errorf("idAuthorized(%q, %q) = %v, want %v", c.id, c.authorized, got, c.want)
		}
	}
}

func TestRewriteURL(t *testing.T) {
	cases := []struct{ in, want, wantErr string }{
		{"http://source-watcher.ns.svc.cluster.local./sha256/x.tar.gz", "https://source-watcher.ns.svc.cluster.local./sha256/x.tar.gz", ""},
		{"http://host:1234/path", "https://host:1234/path", ""},
		{"https://host/path", "https://host/path", ""},
		{"", "", "bad artifact url"},
		{"file:///tmp/x", "", "not http/https"},
	}
	for _, c := range cases {
		got, err := rewriteURL(c.in)
		if c.wantErr != "" {
			if err == nil || !contains(err.Error(), c.wantErr) {
				t.Errorf("rewriteURL(%q) error = %v, want %q", c.in, err, c.wantErr)
			}
			continue
		}
		if err != nil || got != c.want {
			t.Errorf("rewriteURL(%q) = %q, %v; want %q, nil", c.in, got, err, c.want)
		}
	}
}

func TestClientTLSConfigValidation(t *testing.T) {
	if _, err := clientTLSConfig(nil, x509.NewCertPool(), ""); err == nil {
		t.Fatal("empty server ID must be refused")
	}
	if _, err := clientTLSConfig(nil, x509.NewCertPool(), "not-a-spiffe-id"); err == nil {
		t.Fatal("a non-SPIFFE server ID must be refused")
	}
	// A prefix (trailing slash) is a legitimate RFC-0014 value.
	if _, err := clientTLSConfig(nil, x509.NewCertPool(), "spiffe://td/ns/flux-system/sa/"); err != nil {
		t.Fatalf("prefix server ID refused: %v", err)
	}
}

// TestMTLSHandshakeMatrix runs the four-way matrix against one TLS server that
// (like the gated source-watcher) requires and authorizes client SVIDs.
func TestMTLSHandshakeMatrix(t *testing.T) {
	rootCert, rootKey := newCA(t)
	roots := x509.NewCertPool()
	roots.AddCert(rootCert)

	serverCert := newSVID(t, rootCert, rootKey, tdServerID)
	badServerCert := newSVID(t, rootCert, rootKey, tdImpostor)
	clientCert := newSVID(t, rootCert, rootKey, tdClientID)
	impostorCert := newSVID(t, rootCert, rootKey, tdImpostor)

	// The server gate: require client certs chaining to the bundle, then
	// authorize the client's SPIFFE ID — the shape source-watcher's
	// --authorized-artifact-client-spiffe-id produces.
	serverTLS := &tls.Config{
		Certificates: []tls.Certificate{serverCert},
		ClientAuth:   tls.RequireAndVerifyClientCert,
		ClientCAs:    roots,
		MinVersion:   tls.VersionTLS12,
		VerifyPeerCertificate: func(rawCerts [][]byte, _ [][]*x509.Certificate) error {
			leaf, err := x509.ParseCertificate(rawCerts[0])
			if err != nil {
				return err
			}
			for _, uri := range leaf.URIs {
				if uri != nil && uri.Scheme == "spiffe" && uri.String() == tdClientID {
					return nil
				}
			}
			return fmt.Errorf("unauthorized client SPIFFE ID")
		},
	}
	srv := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		fmt.Fprint(w, "ok")
	}))
	srv.TLS = serverTLS
	srv.StartTLS()
	defer srv.Close()

	get := func(name string, clientCfg *tls.Config) error {
		client := &http.Client{Transport: &http.Transport{TLSClientConfig: clientCfg}, Timeout: 5 * time.Second}
		resp, err := client.Get(srv.URL)
		if err != nil {
			return err
		}
		resp.Body.Close()
		return nil
	}

	// 1. Authorized SVID → the fetch succeeds.
	cfg, err := clientTLSConfig([]tls.Certificate{clientCert}, roots, tdServerID)
	if err != nil {
		t.Fatalf("clientTLSConfig: %v", err)
	}
	if err := get("authorized", cfg); err != nil {
		t.Fatalf("authorized client was refused: %v", err)
	}

	// 2. Valid but unauthorized SVID → refused at the handshake (the live
	// "impostor" case; a valid cert alone proves nothing).
	cfg, err = clientTLSConfig([]tls.Certificate{impostorCert}, roots, tdServerID)
	if err != nil {
		t.Fatalf("clientTLSConfig: %v", err)
	}
	if err := get("impostor", cfg); err == nil {
		t.Fatal("an unauthorized client SVID was accepted")
	}

	// 3. No certificate at all → refused at the handshake (the live
	// "unauthorized pod without an SVID" case).
	if err := get("certless", &tls.Config{RootCAs: roots, MinVersion: tls.VersionTLS12}); err == nil {
		t.Fatal("a certless TLS client was accepted")
	}

	// 4. The server presents an unauthorized SPIFFE ID → OUR config refuses it
	// (client-side server authorization).
	badServer := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {}))
	badServer.TLS = &tls.Config{Certificates: []tls.Certificate{badServerCert}, MinVersion: tls.VersionTLS12}
	badServer.StartTLS()
	defer badServer.Close()
	client := &http.Client{Transport: &http.Transport{TLSClientConfig: cfg}, Timeout: 5 * time.Second}
	if resp, err := client.Get(badServer.URL); err == nil {
		resp.Body.Close()
		t.Fatal("a server with an unauthorized SPIFFE ID was accepted")
	}
}

// TestFetchAndSwapOverMTLS runs the whole phase-17 path: a plain-http URL,
// TLS resolver on, digest verified, the https URL recorded in artifact.json.
func TestFetchAndSwapOverMTLS(t *testing.T) {
	rootCert, rootKey := newCA(t)
	roots := x509.NewCertPool()
	roots.AddCert(rootCert)
	serverCert := newSVID(t, rootCert, rootKey, tdServerID)
	clientCert := newSVID(t, rootCert, rootKey, tdClientID)

	ball := makeTarball(t, map[string]string{"tickets.md": "phase 17"})
	srv := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/tar+gzip")
		_, _ = w.Write(ball)
	}))
	srv.TLS = &tls.Config{
		Certificates: []tls.Certificate{serverCert},
		ClientAuth:   tls.RequireAndVerifyClientCert,
		ClientCAs:    roots,
		MinVersion:   tls.VersionTLS12,
	}
	srv.StartTLS()
	defer srv.Close()

	// A plain-http URL, like the ExternalArtifact status serves; the resolver
	// upgrades it in memory.
	url := "http" + srv.URL[len("https"):]

	authorized := func() (*tls.Config, error) {
		return clientTLSConfig([]tls.Certificate{clientCert}, roots, tdServerID)
	}
	root := t.TempDir()
	swapped, err := FetchAndSwap(context.Background(), url, shaOf(ball), root, CoreOpts{TLS: authorized, Source: "test", Retries: 1, Keep: 3, MaxDownloadSz: 10 << 20, MaxUntarSz: 20 << 20})
	if err != nil || !swapped {
		t.Fatalf("FetchAndSwap over mTLS = %v, %v", swapped, err)
	}
	meta := readMeta(t, filepath.Join(root, "current", "artifact.json"))
	if meta.URL != "https"+srv.URL[len("https"):] {
		t.Fatalf("artifact.json url = %q, want the rewritten https url", meta.URL)
	}

	// And a wrong server ID fails the fetch (the previous tree keeps serving).
	root2 := t.TempDir()
	wrongID := func() (*tls.Config, error) {
		return clientTLSConfig([]tls.Certificate{clientCert}, roots, tdImpostor)
	}
	if _, err := FetchAndSwap(context.Background(), url, shaOf(ball), root2, CoreOpts{TLS: wrongID, Source: "test", Retries: 1, Keep: 3, MaxDownloadSz: 10 << 20, MaxUntarSz: 20 << 20}); err == nil {
		t.Fatal("the fetch succeeded against an unauthorized server ID")
	}
}

// --- test PKI ---

func newCA(t *testing.T) (*x509.Certificate, *ecdsa.PrivateKey) {
	t.Helper()
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	tmpl := &x509.Certificate{
		SerialNumber:          big.NewInt(1),
		Subject:               pkix.Name{CommonName: "mtls-test-root"},
		NotBefore:             time.Now().Add(-time.Hour),
		NotAfter:              time.Now().Add(time.Hour),
		IsCA:                  true,
		KeyUsage:              x509.KeyUsageCertSign | x509.KeyUsageDigitalSignature,
		BasicConstraintsValid: true,
	}
	return issue(t, tmpl, tmpl, key, key), key
}

func newSVID(t *testing.T, ca *x509.Certificate, caKey *ecdsa.PrivateKey, spiffeID string) tls.Certificate {
	t.Helper()
	uri, err := url.Parse(spiffeID)
	if err != nil {
		t.Fatalf("bad test SPIFFE ID: %v", err)
	}
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	tmpl := &x509.Certificate{
		SerialNumber:          big.NewInt(time.Now().UnixNano()),
		Subject:               pkix.Name{CommonName: spiffeID},
		NotBefore:             time.Now().Add(-time.Hour),
		NotAfter:              time.Now().Add(time.Hour),
		KeyUsage:              x509.KeyUsageDigitalSignature | x509.KeyUsageKeyEncipherment,
		ExtKeyUsage:           []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth, x509.ExtKeyUsageClientAuth},
		BasicConstraintsValid: true,
		URIs:                  []*url.URL{uri},
	}
	cert := issue(t, tmpl, ca, key, caKey)
	return tls.Certificate{Certificate: [][]byte{cert.Raw, ca.Raw}, PrivateKey: key}
}

func issue(t *testing.T, tmpl, signer *x509.Certificate, key, signerKey *ecdsa.PrivateKey) *x509.Certificate {
	t.Helper()
	der, err := x509.CreateCertificate(rand.Reader, tmpl, signer, &key.PublicKey, signerKey)
	if err != nil {
		t.Fatalf("issue certificate: %v", err)
	}
	cert, err := x509.ParseCertificate(der)
	if err != nil {
		t.Fatalf("parse certificate: %v", err)
	}
	return cert
}

func contains(haystack, needle string) bool { return strings.Contains(haystack, needle) }

// --- test PKI ---

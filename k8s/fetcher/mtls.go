package main

// mtls.go is the fetcher's opt-in SPIFFE mTLS support (T-0037 phase 17, Flux
// RFC-0014): when enabled, the artifact fetch presents the workload's X509-SVID
// (from the SPIFFE Workload API socket) and requires the artifact server's
// certificate to carry an authorized SPIFFE ID — the server refuses anything
// else at the TLS handshake. The URL itself is upgraded http:// → https:// in
// memory (RFC-0014's stateless migration; the ExternalArtifact's
// .status.artifact.url is never modified).

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"net/url"
	"os"
	"strings"

	"github.com/spiffe/go-spiffe/v2/spiffeid"
	"github.com/spiffe/go-spiffe/v2/workloadapi"
)

// defaultSPIFFESocket is the standard SPIRE agent Workload API path (the value
// Flux's RFC-0014 wiring uses).
const defaultSPIFFESocket = "unix:///spiffe-workload-api/spire-agent.sock"

// TLSSpec carries the mTLS tunables shared by both modes (the --mtls,
// --spiffe-socket and --spiffe-server-id flags).
type TLSSpec struct {
	Enabled  bool
	Socket   string // Workload API UDS; empty falls back to $SPIFFE_ENDPOINT_SOCKET, then the default
	ServerID string // the authorized server SPIFFE ID (exact, or a prefix ending in '/')
}

// resolveSocket applies the fallback chain: explicit flag → RFC-0014's
// SPIFFE_ENDPOINT_SOCKET env → the standard SPIRE agent socket.
func resolveSocket(socket string) string {
	if socket != "" {
		return socket
	}
	if env := os.Getenv("SPIFFE_ENDPOINT_SOCKET"); env != "" {
		return env
	}
	return defaultSPIFFESocket
}

// setupTLS, when spec.Enabled, opens the Workload API source (blocking until
// the first SVID arrives) and returns the per-fetch TLS resolver plus a close
// func. When disabled it returns a nil resolver (plain HTTP, exactly as
// before) and a no-op close.
func setupTLS(ctx context.Context, spec TLSSpec) (tlsFn func() (*tls.Config, error), close func(), err error) {
	if !spec.Enabled {
		return nil, func() {}, nil
	}
	if spec.ServerID == "" {
		return nil, nil, errors.New("mTLS: --spiffe-server-id is required with --mtls")
	}
	src, err := newX509Source(ctx, resolveSocket(spec.Socket))
	if err != nil {
		return nil, nil, err
	}
	return func() (*tls.Config, error) {
		return tlsConfigFromSource(src, spec.ServerID)
	}, func() { _ = src.Close() }, nil
}

// newX509Source opens the SPIFFE Workload API at socket and blocks until the
// initial SVID + bundle update arrives. One source per process: it keeps the
// material fresh (SPIRE rotates the SVID; the getters always return the
// current one) and must be closed when done.
func newX509Source(ctx context.Context, socket string) (*workloadapi.X509Source, error) {
	opts := []workloadapi.X509SourceOption{workloadapi.WithClientOptions(workloadapi.WithAddr(socket))}
	return workloadapi.NewX509Source(ctx, opts...)
}

// tlsConfigFromSource builds the mTLS client config from the source's CURRENT
// SVID and trust bundle — resolved per fetch so a long-lived watcher never
// presents a stale certificate.
func tlsConfigFromSource(src *workloadapi.X509Source, serverID string) (*tls.Config, error) {
	svid, err := src.GetX509SVID()
	if err != nil {
		return nil, fmt.Errorf("mTLS: no X509-SVID from the Workload API: %w", err)
	}
	bundle, err := src.GetX509BundleForTrustDomain(svid.ID.TrustDomain())
	if err != nil {
		return nil, fmt.Errorf("mTLS: no trust bundle for %q: %w", svid.ID.TrustDomain(), err)
	}
	roots := x509.NewCertPool()
	for _, c := range bundle.X509Authorities() {
		roots.AddCert(c)
	}
	chain := make([][]byte, 0, len(svid.Certificates))
	for _, c := range svid.Certificates {
		chain = append(chain, c.Raw)
	}
	certs := []tls.Certificate{{Certificate: chain, PrivateKey: svid.PrivateKey}}
	return clientTLSConfig(certs, roots, serverID)
}

// clientTLSConfig is the pure mTLS assembly (what the unit tests exercise): a
// *tls.Config presenting certificates and authorizing the server's SPIFFE ID.
// The server must present a certificate chaining to roots whose leaf carries
// an authorized SPIFFE ID in its URI SANs — RFC-0014's "SPIFFE TLS is always
// mTLS". DNS-hostname verification does not apply (SPIFFE certs carry URI
// SANs, not DNS names); the chain + ID check below replaces it.
func clientTLSConfig(certificates []tls.Certificate, roots *x509.CertPool, serverID string) (*tls.Config, error) {
	if serverID == "" {
		return nil, errors.New("mTLS: an authorized server SPIFFE ID is required")
	}
	if _, err := spiffeid.FromString(strings.TrimSuffix(serverID, "/")); err != nil {
		return nil, fmt.Errorf("mTLS: bad server SPIFFE ID %q: %w", serverID, err)
	}
	return &tls.Config{
		Certificates: certificates,
		MinVersion:   tls.VersionTLS12,
		// Replaced by the verification below: chain trust against the SPIFFE
		// bundle plus the authorized-ID check (SPIFFE certs have URI SANs, so
		// the standard DNS-hostname path cannot apply).
		InsecureSkipVerify:    true,
		VerifyPeerCertificate: verifyServer(roots, serverID),
	}, nil
}

// verifyServer is the peer-verification callback: parse the presented chain,
// verify it against the trust bundle's roots, then require an authorized
// SPIFFE ID on the leaf's URI SANs.
func verifyServer(roots *x509.CertPool, serverID string) func([][]byte, [][]*x509.Certificate) error {
	return func(rawCerts [][]byte, _ [][]*x509.Certificate) error {
		if len(rawCerts) == 0 {
			return errors.New("mTLS: the server presented no certificate")
		}
		leaf, err := x509.ParseCertificate(rawCerts[0])
		if err != nil {
			return fmt.Errorf("mTLS: bad server certificate: %w", err)
		}
		inters := x509.NewCertPool()
		for _, raw := range rawCerts[1:] {
			c, err := x509.ParseCertificate(raw)
			if err != nil {
				return fmt.Errorf("mTLS: bad server chain certificate: %w", err)
			}
			inters.AddCert(c)
		}
		if _, err := leaf.Verify(x509.VerifyOptions{Roots: roots, Intermediates: inters}); err != nil {
			return fmt.Errorf("mTLS: server certificate is not trusted: %w", err)
		}
		for _, uri := range leaf.URIs {
			if uri != nil && uri.Scheme == "spiffe" && idAuthorized(uri.String(), serverID) {
				return nil
			}
		}
		return fmt.Errorf("mTLS: the server's SPIFFE ID is not authorized (want %q)", serverID)
	}
}

// idAuthorized says whether spiffeID matches the authorized value: an exact
// match, or a prefix match when the authorized value ends in '/' (RFC-0014:
// SPIFFE IDs never end in a slash, so a trailing slash can only mean a prefix).
func idAuthorized(spiffeID, authorized string) bool {
	if spiffeID == "" || authorized == "" {
		return false
	}
	if strings.HasSuffix(authorized, "/") {
		return strings.HasPrefix(spiffeID, authorized)
	}
	return spiffeID == authorized
}

// rewriteURL upgrades the artifact URL's scheme to https (and refuses
// non-HTTP schemes). The host, port and path are kept — by the RFC-0014
// convention the artifact server's Service carries a named https port (443 →
// the same pod port), so a portless URL dials :443.
func rewriteURL(raw string) (string, error) {
	if raw == "" {
		return "", errors.New("bad artifact url: empty")
	}
	u, err := url.Parse(raw)
	if err != nil {
		return "", fmt.Errorf("bad artifact url %q: %w", raw, err)
	}
	switch u.Scheme {
	case "http":
		u.Scheme = "https"
	case "https":
		// already upgraded
	default:
		return "", fmt.Errorf("mTLS: artifact url scheme %q is not http/https", u.Scheme)
	}
	return u.String(), nil
}

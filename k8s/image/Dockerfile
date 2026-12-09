# The chudmax fetcher image: the artifact sidecar only. The pod's MCP server
# runs in its own container (the chart's default is the published canonical
# ticket server, k8s/tickets-mcp/ — bring your own by overriding values);
# nothing else belongs in this image.
#
# Build context is k8s/ (not the repo root):
#
#   podman build --platform linux/amd64,linux/arm64 \
#     --manifest <name>:<tag> -f k8s/image/Dockerfile k8s
#
# The whole manifest-list build is emulation-free: both the Go builder and the
# user-file stage are pinned to $BUILDPLATFORM (the Go stage cross-compiles per
# TARGETARCH; the users stage generates the final base's own /etc/passwd and
# /etc/group plus the nonroot entry, so the final stage needs no RUN at all —
# every RUN in a manifest-list build otherwise executes target-arch binaries
# and wants qemu binfmt).

FROM --platform=$BUILDPLATFORM golang:1.27-alpine AS build
WORKDIR /src
COPY fetcher/go.mod fetcher/go.sum ./
RUN go mod download
COPY fetcher/ ./
ARG TARGETOS=linux
ARG TARGETARCH=amd64
RUN CGO_ENABLED=0 GOOS="$TARGETOS" GOARCH="$TARGETARCH" \
    go build -trimpath -ldflags="-s -w" -o "/out/fetcher" .

# The binary statically links its Go module dependencies, so the image
# redistributes them. Collect the license, notice, patent and author files of
# exactly the packages linked for this target (plus Go's own, for the standard
# library) so the image carries them. Each linked package directory is walked
# up to its module root, because some modules keep a separate license beside
# third-party code nested below the root; a nested file lands under the same
# relative path. A module without any such file at its root fails the build
# instead of shipping without its notice.
#
# MPL-2.0 asks that recipients of a binary be told where the source is, so the
# modules whose license files carry the MPL text are also listed, with their
# versions, in MPL-2.0-SOURCE.txt.
RUN set -eu; \
    names="( -iname LICEN[SC]E* -o -iname COPYING* -o -iname NOTICE* -o -iname PATENTS* -o -iname AUTHORS* )"; \
    GOOS="$TARGETOS" GOARCH="$TARGETARCH" go list -deps \
      -f '{{with .Module}}{{if not .Main}}{{.Path}} {{.Version}} {{.Dir}} {{$.Dir}}{{end}}{{end}}' . \
      | sort -u > /tmp/packages; \
    test -s /tmp/packages; \
    set -f; \
    while read -r mod ver mdir pdir; do \
      d="$pdir"; \
      while :; do \
        dest="/out/licenses/$mod${d#"$mdir"}"; \
        find "$d" -maxdepth 1 -type f ! -name '*.go' $names \
          -exec sh -c 'mkdir -p "$1" && cp "$2" "$1/"' _ "$dest" {} \; ; \
        [ "$d" != "$mdir" ] || break; \
        d="$(dirname "$d")"; \
      done; \
    done < /tmp/packages; \
    set +f; \
    : > /tmp/mpl; \
    cut -d' ' -f1,2 /tmp/packages | sort -u | while read -r mod ver; do \
      [ -n "$(find "/out/licenses/$mod" -maxdepth 1 -type f 2>/dev/null)" ] \
        || { echo "no license file in $mod"; exit 1; }; \
      if find "/out/licenses/$mod" -maxdepth 1 -type f -exec cat {} + \
          | grep -q 'Mozilla Public License'; then \
        echo "  $mod $ver  https://$mod" >> /tmp/mpl; \
      fi; \
    done; \
    if [ -s /tmp/mpl ]; then \
      { echo "The fetcher binary (/usr/local/bin/fetcher) links the Go modules below, which"; \
        echo "are licensed, in whole or in part, under the Mozilla Public License 2.0. They"; \
        echo "are used unmodified. Their source code is available at the address shown, at"; \
        echo "the version shown, and from the Go module proxy (go mod download MODULE@VERSION)."; \
        echo "The license text is in each module's directory beside this file."; \
        echo; \
        cat /tmp/mpl; } > /out/licenses/MPL-2.0-SOURCE.txt; \
    fi; \
    mkdir -p /out/licenses/go; \
    cp "$(go env GOROOT)/LICENSE" "$(go env GOROOT)/PATENTS" /out/licenses/go/

# The final stage's user, generated FROM the exact same alpine base so there is
# no drift: the base's own passwd/group plus the nonroot entry (uid/gid 65532,
# the distroless convention). alpine's base already carries the CA bundle the
# fetcher needs for the kube-apiserver's HTTPS.
FROM --platform=$BUILDPLATFORM alpine:3.22 AS users
RUN { cat /etc/passwd; echo "nonroot:x:65532:65532:Linux User,,,:/:/sbin/nologin"; } > /passwd \
 && { cat /etc/group;  echo "nonroot:x:65532:"; } > /group

FROM alpine:3.22
# GHCR links the published image to this repo via this label.
LABEL org.opencontainers.image.source=https://github.com/urmanac/chudmax-mcp
# The fetcher is Apache-2.0 (the repository's LICENSE). The label names the
# license of this project's own software; the linked Go modules and the alpine
# base keep their own licenses (THIRD_PARTY_NOTICES.md in the repository, and
# /usr/share/licenses/fetcher in the image).
LABEL org.opencontainers.image.licenses=Apache-2.0
COPY --from=users /passwd /etc/passwd
COPY --from=users /group /etc/group
COPY --from=build /out/fetcher /usr/local/bin/fetcher
COPY --from=build /out/licenses /usr/share/licenses/fetcher
# This project's own license and notice. The build context is k8s/, so these
# are the copies kept there, byte-identical to the repository root's (CI checks).
COPY LICENSE NOTICE /usr/share/licenses/chudmax-mcp/
USER 65532:65532
ENTRYPOINT ["/usr/local/bin/fetcher"]

#!/usr/bin/env bash
# Verifies the publish.yml create-release extraction+append steps against the real CHANGELOG.md.
set -euo pipefail
cd /tmp/rc-test

TAG="v0.2.0"
awk -v tag="${TAG}" '
  index($0, "## [" tag "]") == 1 { on = 1; next }
  on && /^## / { exit }
  on { print }
' CHANGELOG.md > release-notes.md
[ -s release-notes.md ] || { echo "FAIL: empty extraction"; exit 1; }

VER="${TAG#v}"
{
  printf '\n### Artifacts (cosign-signed, keyless)\n'
  printf -- '- Image: `ghcr.io/urmanac/chudmax/fetcher:%s`\n' "${VER}"
  printf -- '- Image: `ghcr.io/urmanac/chudmax/tickets-mcp:%s`\n' "${VER}"
  printf -- '- Chart: `oci://ghcr.io/urmanac/chudmax-mcp` version `%s`\n' "${VER}"
  printf -- '- publish.yml run: https://github.com/urmanac/chudmax-mcp/actions/runs/%s\n' "1234567890"
} >> release-notes.md

echo "== total lines: $(wc -l < release-notes.md)"
echo "== last 6 lines:"
tail -6 release-notes.md
echo "== changelog bullets intact: $(grep -c '^- ' release-notes.md)"

#!/usr/bin/env bash
# Each setting below must stop the render, and say why.
set -euo pipefail
chart="$(cd "$(dirname "$0")" && pwd)"
refuses() { # <the setting> <a part of the reason>
  if out="$(helm template rel "$chart" -f "$chart/ci-values.yaml" --set "$1" 2>&1)"; then
    echo "FAIL: rendered with $1"; exit 1
  fi
  case "$out" in *"$2"*) echo "refused, as it should: $1" ;; *) echo "FAIL: $1 gave: $out"; exit 1 ;; esac
}
refuses auth.pageKey.existingSecret=   "the page never runs without a key"
refuses engine.apiKey.existingSecret=  "engine.apiKey.existingSecret is required"
refuses engine.url=                    "engine.url is required"
refuses auth.mode=oidc                 "does not exist yet"
refuses auth.mode=none                 "does not exist yet"

#!/usr/bin/env python3
"""upstream_event.py - Flux's news of a new upstream Hermes Agent release (T-0053).

The script of Hermes's webhook route `flux-image-news`. Flux's Alert posts one event when
ImagePolicy flux-system/hermes-upstream-stable selects a new tag; the event arrives here as JSON on
stdin. This script:

- takes the tag from the event's message ("Latest image tag for ... resolved to vX.Y.Z");
- writes it to the brief's state file as the newest upstream release, which is where
  daily_brief.py reads it (neither script asks a registry what the newest release is);
- runs the same upgrade check as the morning brief, at once: mirror sync started if the mirror
  lacks the release, published advisories checked against the version that runs;
- prints {"facts": "..."} for the route's prompt when the release is newer than what runs.

Anything else (another object, a message with no tag, a release that already runs) prints nothing,
and Hermes ignores the webhook without calling a model.
"""
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import daily_brief as brief  # noqa: E402

POLICY = "hermes-upstream-stable"
TAG = re.compile(r"resolved to (v\d+\.\d+\.\d+)\b")


def main():
    # What arrives is somebody else's JSON: any of it can be another kind of thing than expected.
    try:
        event = json.load(sys.stdin)
    except (ValueError, RecursionError):
        return 0
    obj = event.get("involvedObject") if isinstance(event, dict) else None
    if not isinstance(obj, dict) or obj.get("kind") != "ImagePolicy" or obj.get("name") != POLICY:
        return 0
    message = event.get("message")
    m = TAG.search(message) if isinstance(message, str) else None
    if not m:
        return 0
    tag = m.group(1)
    if not brief.ver(tag):
        return 0                      # a date-style tag (v2026.9.24): not a version

    try:
        state = json.load(open(brief.STATE))
    except (OSError, ValueError):
        state = {}
    if not isinstance(state, dict):
        state = {}
    known = state.get("upstream_latest")
    # Only a version that can be read makes this one old. Anything else kept there (a number, a
    # date-style tag) would otherwise turn every later release into "not news", for good.
    if brief.ver(known) and not brief.rv_newer(tag, known) and tag != known:
        return 0                      # older than what is already known: not news
    state["upstream_latest"] = tag
    with open(brief.STATE, "w") as f:
        json.dump(state, f)

    lines, _ = brief.upgrade_check(force_wake=True)
    pending = any(l.startswith(brief.UPGRADE) for l in lines)
    if not pending:
        return 0                      # the release already runs: nothing to tell
    print(json.dumps({"facts": "Flux reports a new upstream Hermes Agent release: " + tag + ".\n\n"
                               + "\n".join(lines)}))
    return 0


if __name__ == "__main__":
    sys.exit(main())

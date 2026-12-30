#!/usr/bin/env python3
"""version_event.py - Flux's news of a new version of anything flux-retro tracks (T-0053).

The script of Hermes's webhook route `flux-version-news`. Flux's Alert `tracked-versions` posts one
event each time an ImagePolicy made by flux-retro selects another tag; the event arrives as JSON on
stdin. This prints {"facts": "..."} for the route's prompt, or nothing, and then Hermes ignores the
webhook without calling a model. Nothing is printed for:

- another kind of object, or a message with no previous tag (a row that was just tracked);
- a tag that is not newer than the previous one (somebody narrowed a range);
- an image and tag already told: a row can have two policies, its own and `<name>.newest`, and two
  rows can run one image, so one release can arrive several times.

When a row's two policies choose the same version, their events arrive together and in any order. The
version is then inside the range, and only the event of the row's own policy says so. So an event from
`<name>.newest` waits VERSION_WAIT seconds and is told only if no other event told that version meanwhile.
Keep the wait well under Hermes's limit for a script (30 seconds) and the Provider's `timeout`.

It asks nothing of any registry or of the cluster. State: VERSION_STATE, the last tag told per image;
its folder is made if it is missing.
"""
import fcntl
import json
import os
import re
import sys
import time

STATE = os.environ.get("VERSION_STATE", "/opt/data/repo-read/version-state.json")
WAIT = float(os.environ.get("VERSION_WAIT", "5"))
MESSAGE = re.compile(r"^Latest image tag for (\S+) resolved to (\S+) \(previously (\S+):([^:/\s)]+)\)")
VERSION = re.compile(r"^v?(\d+)\.(\d+)\.(\d+)$")


def ver(tag):
    m = VERSION.match(tag)
    return tuple(map(int, m.groups())) if m else None


def facts(event):
    """(image, tag, text, newest), or None when the event is not news."""
    if not isinstance(event, dict):
        return None
    # What arrives is somebody else's JSON: any field can be another kind of thing than expected.
    obj, message = event.get("involvedObject"), event.get("message")
    m = MESSAGE.match(message) if isinstance(message, str) else None
    if not isinstance(obj, dict) or obj.get("kind") != "ImagePolicy" or not m:
        return None
    image, tag, _, old = m.groups()
    new_v, old_v = ver(tag), ver(old)
    if tag == old or (new_v and old_v and new_v < old_v):
        return None
    name = obj.get("name") if isinstance(obj.get("name"), str) else ""
    newest = name.endswith(".newest")
    if newest:
        why = "the newest version there is; it may be outside the range this row follows"
    else:
        why = "inside the range this row follows; if the row is automated, Flux commits it by itself"
    lines = [f"Flux found a new version of {image}: {old} -> {tag}.",
             f"- tracked by: {obj.get('namespace')}/{name}",
             f"- this is {why}"]
    if new_v and old_v:
        step = "major" if new_v[0] != old_v[0] else "minor" if new_v[1] != old_v[1] else "patch"
        lines.append(f"- by its number this is a {step} version")
    return image, tag, "\n".join(lines), newest


def first_time(image, tag):
    """Records image:tag; False when it was the last one told. Two events can arrive at once."""
    os.makedirs(os.path.dirname(os.path.abspath(STATE)), exist_ok=True)
    with open(STATE, "a+") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        f.seek(0)
        try:
            state = json.load(f)
        except ValueError:
            state = {}
        if not isinstance(state, dict):
            state = {}
        if state.get(image) == tag:
            return False
        state[image] = tag
        f.seek(0)
        f.truncate()
        json.dump(state, f)
    return True


def news(stream):
    """The facts of the event on stream, or None when there is nothing to tell."""
    try:
        found = facts(json.load(stream))
    except (ValueError, RecursionError):
        return None
    if not found:
        return None
    image, tag, text, newest = found
    if newest:
        time.sleep(WAIT)
    return text if first_time(image, tag) else None


def main():
    text = news(sys.stdin)
    if text:
        print(json.dumps({"facts": text}))
    return 0


if __name__ == "__main__":
    sys.exit(main())

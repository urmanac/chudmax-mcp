#!/usr/bin/env python3
"""version_note.py - keep Flux's news of new versions for the morning brief, and say nothing now.

Use it as the script of Hermes's webhook route `flux-version-news` in place of version_event.py, which
must be next to it: the same events are news, and each version is noted once. This one writes the facts to
VERSION_NEWS and prints nothing, so Hermes calls no model and sends no message. daily_brief.py reads
the file at 08:00. To be told at once again, give the route version_event.py.
"""
import fcntl
import json
import os
import sys

import version_event

NEWS = os.environ.get("VERSION_NEWS", "/opt/data/repo-read/version-news.jsonl")


def main():
    text = version_event.news(sys.stdin)
    if text:
        os.makedirs(os.path.dirname(os.path.abspath(NEWS)), exist_ok=True)
        with open(NEWS, "a") as f:
            fcntl.flock(f, fcntl.LOCK_EX)
            f.write(json.dumps({"facts": text}) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())

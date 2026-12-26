"""Starts the Strata web page in front of the model at STRATA_ENGINE_URL.

STRATA_ENGINE_URL       the model's server, for example http://engine:8080 (no /v1)
STRATA_API_KEY          the key the page asks people for
STRATA_ENGINE_API_KEY   the key the page sends to the model's server

/config/strata/mcp.json    optional: the tool servers (keys in it: mount it from a Secret)
/skills/<name>/SKILL.md    optional: the skills

Strata itself only warns when it has no key. A page without one is open to everyone who can reach it, so this stops
instead, with exit code 2.
"""
import os
import sys

PORT = "8080"
missing = [name for name in ("STRATA_ENGINE_URL", "STRATA_API_KEY", "STRATA_ENGINE_API_KEY")
           if os.environ.get(name, "").strip().lower() in ("", "none")]
if missing:
    print("NOT STARTED: not set: " + ", ".join(missing), file=sys.stderr)
    sys.exit(2)
server = "/opt/strata/serve/server.py"
os.chdir(os.path.dirname(server))
os.execv(sys.executable, [sys.executable, server, "--engine", "remote", "--engine-url", os.environ["STRATA_ENGINE_URL"],
                          "--host", "0.0.0.0", "--port", PORT])

# Mecris for the house: five readings over MCP, nothing that writes.
# It has no sign-in on purpose, so it holds only harmless readings. Anything sensitive or risky in Mecris needs OIDC and
# never goes in here.
#
# The source is seven files of kingdonb/mecris at one commit; SOURCE.sha256 has their checksums. For a newer Mecris change
# MECRIS_COMMIT and that file together.
#
#   podman build -t mecris-house k8s/mecris-house
#
# Settings, both from a Secret:
#   NEON_DB_URL       any PostgreSQL address
#   DEFAULT_USER_ID   whose readings
# Without one of them it stops with exit code 2 and says which.

FROM docker.io/library/python:3.12-slim-trixie@sha256:df5f432ededef71dda688441d1e57f631b2427541ac6cce5cf65da41745d3f76 AS source
ARG MECRIS_COMMIT=f9d270b9db33ae61bfefc05741b6ea759a629a46
ARG FROM_URL=https://raw.githubusercontent.com/kingdonb/mecris/${MECRIS_COMMIT}
ADD ${FROM_URL}/house_mcp.py ${FROM_URL}/claude_plan_usage.py ${FROM_URL}/claude_statusline.py ${FROM_URL}/groq_odometer_tracker.py ${FROM_URL}/LICENSE.md /app/
ADD ${FROM_URL}/services/credentials_manager.py ${FROM_URL}/services/health_checker.py /app/services/
ADD ${FROM_URL}/contracts/pulse_roles.json /app/contracts/
COPY SOURCE.sha256 /SOURCE.sha256
RUN cd /app && sha256sum --check --strict /SOURCE.sha256 && chmod -R a+rX,go-w /app

FROM docker.io/library/python:3.12-slim-trixie@sha256:df5f432ededef71dda688441d1e57f631b2427541ac6cce5cf65da41745d3f76
LABEL org.opencontainers.image.source=https://github.com/urmanac/chudmax-mcp
# The versions of Mecris's own lock file, with checksums (uv pip compile --generate-hashes).
COPY requirements.txt /requirements.txt
RUN pip install --no-cache-dir --disable-pip-version-check --root-user-action=ignore --require-hashes --only-binary :all: -r /requirements.txt
COPY --from=source /app /app
WORKDIR /app
ENV HOME=/tmp PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
USER 65532:65532
EXPOSE 8765
ENTRYPOINT ["python", "/app/house_mcp.py", "--http", "8765", "--host", "0.0.0.0"]

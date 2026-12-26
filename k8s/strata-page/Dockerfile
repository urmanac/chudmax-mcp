# The Strata web page: chat, tools and skills, in front of a model that runs on another computer.
# It holds no model and needs no graphics card.
#
# Made from the signed Linux package of a Strata fork release, not from a checkout: the checksum below is the one in
# that release's signed feed. For a new release change the three ARGs together.
#
#   podman build -t strata-page k8s/strata-page
#
# x86_64 only, as the package is. Settings are described in start.py.

FROM --platform=linux/amd64 docker.io/library/debian:13-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979 AS unpack
ARG STRATA_TAG=v0.2.44-mbp.rtx.1
ARG STRATA_CONTROL=0.1.96
ARG STRATA_SHA256=6561343e87c66e87e8da2b3e8e48d4a44b7feb1e33985290a451425307783abf
ADD https://github.com/kingdonb/Strata/releases/download/${STRATA_TAG}/strata-control-${STRATA_CONTROL}-linux-x86_64.tar.gz /control.tar.gz
RUN echo "${STRATA_SHA256}  /control.tar.gz" | sha256sum --check --strict \
 && mkdir -p /opt/strata && tar -xzf /control.tar.gz -C /opt/strata --no-same-owner \
 && chmod -R a+rX,go-w /opt/strata

# No shell and no package manager; its "nonroot" user is 65532.
FROM --platform=linux/amd64 gcr.io/distroless/cc-debian13:nonroot@sha256:147226966a55b5d45e282d5c504872f2b0abcc2ef2a3a7eba44f8e175f872bdd
LABEL org.opencontainers.image.source=https://github.com/urmanac/chudmax-mcp
COPY --from=unpack /opt/strata /opt/strata
COPY start.py /opt/start.py
# HOME: the page keeps nothing, so a tmpfs is enough and the root can be read-only.
ENV HOME=/tmp XDG_CONFIG_HOME=/config STRATA_SKILLS_DIR=/skills PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
USER 65532:65532
EXPOSE 8080
ENTRYPOINT ["/opt/strata/python/bin/python3", "/opt/start.py"]

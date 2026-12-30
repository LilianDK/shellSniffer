# Docker Hardened Images (free, but they need a login once): docker login dhi.io
# The base images are arguments so the build can be tried with other images. The defaults are the
# ones to use.
ARG UV_IMAGE=dhi.io/uv:0-debian13
ARG BUILD_IMAGE=dhi.io/python:3.12-debian13-dev
ARG RUNTIME_IMAGE=dhi.io/python:3.12-debian13

FROM ${UV_IMAGE} AS uv

# Build stage: has a shell, runs as root
FROM ${BUILD_IMAGE} AS build

ARG PYTHON_BIN=/usr/bin/python3.12
ENV UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_NO_CACHE=1 \
    UV_PYTHON_DOWNLOADS=never

COPY --from=uv /usr/local/bin/uv /usr/local/bin/uv

WORKDIR /app
COPY requirements.txt ./
RUN uv venv --python "$PYTHON_BIN" .venv && uv pip install -r requirements.txt

# Time zones for TZ=..., independent of what the runtime image contains
RUN uv pip install --target /tz tzdata && mv /tz/tzdata/zoneinfo /zoneinfo

RUN mkdir -p /dirs/data

# Runtime stage: no shell, no package manager, runs as user nonroot (65532)
FROM ${RUNTIME_IMAGE}

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    TZDIR=/usr/local/share/zoneinfo \
    HOME=/data \
    SHELLSNIFFER_DIR=/data \
    SHELLSNIFFER_HONEYPOT_DIR=/data/honeypot \
    SHELLSNIFFER_ATUIN=0

WORKDIR /app

# The code belongs to root: the app can read it, but not change it
COPY --from=build /app/.venv ./.venv
COPY --from=build /zoneinfo /usr/local/share/zoneinfo
COPY shellsniffer ./shellsniffer
COPY docker/import_data.py ./docker/import_data.py
COPY --from=build --chown=65532:65532 /dirs/data /data

USER 65532:65532
VOLUME /data
EXPOSE 8765

HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --start-interval=1s --retries=3 \
    CMD ["/app/.venv/bin/python", "-c", "import urllib.request as r; r.urlopen('http://127.0.0.1:8765/api/status', timeout=4)"]

ENTRYPOINT ["/app/.venv/bin/python"]
# --no-proxy-headers: the client address decides who needs the token, so never take it from a header
CMD ["-m", "uvicorn", "shellsniffer.app:app", "--host", "0.0.0.0", "--port", "8765", "--no-proxy-headers", "--log-level", "warning"]

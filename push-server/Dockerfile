# syntax=docker/dockerfile:1
# Paperdeck push server. Build context: ./push-server  (docker build -t paperdeck-push push-server)

FROM python:3.13-slim AS builder
ENV PIP_DISABLE_PIP_VERSION_CHECK=1 PIP_NO_CACHE_DIR=1
RUN python -m venv /opt/venv
COPY requirements.txt /tmp/requirements.txt
# pip is only needed to build the venv; its vendored urllib3/msgpack/setuptools copies carry CVEs of their own
RUN /opt/venv/bin/pip install -r /tmp/requirements.txt \
 && /opt/venv/bin/python -m pip uninstall --yes pip

FROM python:3.13-slim AS runtime
ARG VERSION=0.1.0
ARG VCS_REF=unknown
ARG BUILD_DATE=unknown
LABEL org.opencontainers.image.title="Paperdeck push server" \
      org.opencontainers.image.description="Optional self-hosted push server for the Paperdeck Android client (Paperless-ngx)" \
      org.opencontainers.image.source="https://github.com/daschmidt1994/paperdeck" \
      org.opencontainers.image.url="https://github.com/daschmidt1994/paperdeck" \
      org.opencontainers.image.licenses="GPL-3.0-only" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${VCS_REF}" \
      org.opencontainers.image.created="${BUILD_DATE}"

ENV PATH="/opt/venv/bin:$PATH" \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PAPERDECK_DATA_DIR=/data \
    PAPERDECK_BUILD_VERSION=${VERSION}

# The base image's pip (with its vendored, vulnerable urllib3/msgpack/setuptools) is not used at runtime either
RUN python -m pip uninstall --yes pip \
 && groupadd --gid 10001 paperdeck \
 && useradd --uid 10001 --gid 10001 --no-create-home --shell /usr/sbin/nologin paperdeck \
 && mkdir /data && chown 10001:10001 /data

COPY --from=builder /opt/venv /opt/venv
WORKDIR /app
COPY alembic.ini ./
COPY migrations ./migrations
COPY app ./app

USER 10001:10001
VOLUME /data
EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --retries=3 \
  CMD ["python", "-c", "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8080/healthz', timeout=4).status == 200 else 1)"]

# Apply database migrations, then serve. exec keeps uvicorn as PID 1 so it receives SIGTERM.
CMD ["sh", "-c", "python -m app.cli migrate && exec uvicorn app.main:create_app --factory --host 0.0.0.0 --port 8080 --no-server-header"]

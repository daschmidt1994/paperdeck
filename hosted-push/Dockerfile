# syntax=docker/dockerfile:1
# Paperdeck hosted push relay. Build context: ./hosted-push

FROM python:3.12-slim AS builder
ENV PIP_DISABLE_PIP_VERSION_CHECK=1 PIP_NO_CACHE_DIR=1
RUN python -m venv /opt/venv
COPY requirements.txt /tmp/requirements.txt
# pip is only needed to build the venv; its vendored urllib3/msgpack/setuptools copies carry CVEs of their own
RUN /opt/venv/bin/pip install -r /tmp/requirements.txt \
 && /opt/venv/bin/python -m pip uninstall --yes pip

FROM python:3.12-slim AS runtime
ARG VERSION=0.1.0
ARG VCS_REF=unknown
LABEL org.opencontainers.image.title="Paperdeck hosted push" \
      org.opencontainers.image.description="Central push relay for the Paperdeck client" \
      org.opencontainers.image.source="https://github.com/daschmidt1994/paperdeck" \
      org.opencontainers.image.licenses="GPL-3.0-only" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${VCS_REF}"

ENV PATH="/opt/venv/bin:$PATH" \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    HP_DATA_DIR=/data

# sqlite3 is used by deploy/backup.sh for consistent online backups. The base image's pip is not used at runtime.
RUN python -m pip uninstall --yes pip \
 && apt-get update \
 && apt-get install -y --no-install-recommends sqlite3 \
 && rm -rf /var/lib/apt/lists/* \
 && groupadd --gid 10001 hostedpush \
 && useradd --uid 10001 --gid 10001 --no-create-home --shell /usr/sbin/nologin hostedpush \
 && mkdir /data && chown 10001:10001 /data && chmod 700 /data

COPY --from=builder /opt/venv /opt/venv
WORKDIR /app
COPY alembic.ini ./
COPY migrations ./migrations
COPY hosted_push ./hosted_push

USER 10001:10001
VOLUME /data
EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --retries=3 \
  CMD ["python", "-c", "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8080/healthz', timeout=4).status == 200 else 1)"]

# Exactly one worker: rate limits and the background loops live in process memory.
# No access log: request lines contain instance ids and may contain user names.
CMD ["sh", "-c", "umask 077 && python -m hosted_push.cli migrate && exec uvicorn hosted_push.main:create_app --factory --host 0.0.0.0 --port 8080 --workers 1 --proxy-headers --no-access-log --no-server-header"]

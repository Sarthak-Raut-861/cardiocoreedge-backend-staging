# CardioCoreEdge FastAPI Backend + Digital Twin Container (Phase D2.7)
FROM python:3.11.9-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PORT=8001 \
    CARDIOCORE_ENV=production \
    SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt

WORKDIR /app

# Ensure trusted root CAs for PostgreSQL sslmode=verify-full and create non-root runtime user
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates && rm -rf /var/lib/apt/lists/* \
    && groupadd --system cardiocore && useradd --system --gid cardiocore --create-home cardiocore

COPY requirements-cloud.txt ./requirements-cloud.txt
RUN pip install --upgrade pip==24.3.1 && pip install -r requirements-cloud.txt

# Copy backend source, telemetry, ML artifacts, and Alembic migrations
COPY src ./src
COPY telemetry ./telemetry
COPY web ./web
COPY models ./models
COPY alembic.ini ./alembic.ini
COPY alembic ./alembic

# Remove any accidental local SQLite db/backups inside container image
RUN rm -rf ./web/*.db ./web/backups/* && chown -R cardiocore:cardiocore /app

USER cardiocore

EXPOSE 8001

HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
    CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8001/api/health/ready', timeout=3)" || exit 1

CMD ["sh", "-c", "uvicorn web.server:app --host 0.0.0.0 --port ${PORT:-8001} --timeout-graceful-shutdown 15 --proxy-headers"]

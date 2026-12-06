#!/bin/sh
set -eu
cd "$(dirname "$0")/../backend"
command -v uv >/dev/null || { echo 'Install uv: https://docs.astral.sh/uv/getting-started/installation/' >&2; exit 1; }
uv sync --locked
mkdir -p .local
chmod 700 .local
if [ ! -f .local/server.key ] || [ ! -f .local/server.crt ]; then
    openssl req -x509 -newkey rsa:4096 -sha256 -nodes -days 100 \
        -keyout .local/server.key -out .local/server.crt -subj '/CN=127.0.0.1' \
        -addext 'subjectAltName=IP:127.0.0.1,DNS:localhost' \
        -addext 'extendedKeyUsage=serverAuth'
    chmod 600 .local/server.key
fi
export DATA_DIR="${DATA_DIR:-$PWD/.local/data}"
# Port 8443 and the certificate above are the backend's defaults (config.py); export PORT, TLS_CERT or TLS_KEY to change them.
# Vertex AI tokens last an hour; the backend mints each one from the developer's gcloud sign-in as needed (docs/LocalDevelopment.md).
export VERTEX_PROJECT="${VERTEX_PROJECT:-dreamlog-511515}"
# The model is a deployment fact (wiki 4.3.1); this default passed the free-tier trial calls of 15 October 2026.
export TEXT_MODEL="${TEXT_MODEL:-gemini-3.1-flash-lite}"
export EMBEDDING_MODEL="${EMBEDDING_MODEL:-gemini-embedding-001}"
export IMAGE_MODEL="${IMAGE_MODEL:-gemini-3.1-flash-image}"
export IMAGE_LOCATION="${IMAGE_LOCATION:-global}"
exec uv run --locked python dreamlogd.py

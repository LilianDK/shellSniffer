#!/usr/bin/env bash
# Runs the shellSniffer server as a hardened Docker container (Linux/macOS).
#   bash start-docker.sh                 build, start, open the web UI
#   bash start-docker.sh --import-data   first copy the database from ~/.shellsniffer into the container's volume
#   bash start-docker.sh --no-browser    do not open a browser
# Once, before the first start: docker login dhi.io
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
IMPORT=0; BROWSER=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --import-data) IMPORT=1; shift ;;
    --no-browser) BROWSER=0; shift ;;
    *) echo "Unknown option: $1"; exit 1 ;;
  esac
done

get_env() { sed -n "s/^$1=//p" .env | tail -n 1 | tr -d '\r'; }

# The shell hooks read the token from this file, so container and hooks share it
umask 077
DIR="$HOME/.shellsniffer"
mkdir -p "$DIR"
[[ -s "$DIR/token" ]] || printf '%s' "$(head -c 24 /dev/urandom | base64 | tr '+/' '-_' | tr -d '\n')" > "$DIR/token"
TOKEN="$(tr -d '\r\n' < "$DIR/token")"

[[ -f .env ]] || cp .env.example .env
grep -v '^SHELLSNIFFER_TOKEN=' .env > .env.tmp || true
printf 'SHELLSNIFFER_TOKEN=%s\n' "$TOKEN" >> .env.tmp
mv .env.tmp .env
unset SHELLSNIFFER_TOKEN   # .env decides

docker compose build app || { echo "Build failed. Did you run 'docker login dhi.io' once?"; exit 1; }

if [[ "$IMPORT" == 1 ]]; then
  docker compose stop app
  # a copy that the container's user may read; your own files keep their permissions
  STAGE="$(mktemp -d)"; trap 'rm -rf "$STAGE"' EXIT
  mkdir "$STAGE/import"
  for f in shellsniffer.db shellsniffer.db-wal; do
    if [[ -f "$DIR/$f" ]]; then cp "$DIR/$f" "$STAGE/import/$f"; chmod 644 "$STAGE/import/$f"; fi
  done
  chmod 755 "$STAGE/import"   # the parent stays private (700)
  docker compose run --rm --no-deps -v "$STAGE/import:/import:ro" app docker/import_data.py \
    || echo "Continuing without import."
elif [[ -f "$DIR/shellsniffer.db" ]]; then
  echo "Note: the container has its own database. To take over your existing one: bash start-docker.sh --import-data"
fi

docker compose up -d --wait || { echo "Start failed. Is another shellSniffer server still using the port? Details: docker compose logs app"; exit 1; }

PORT="$(get_env SHELLSNIFFER_PORT)"; PORT="${PORT:-8765}"
echo
echo "shellSniffer is running at http://127.0.0.1:$PORT   (stop: docker compose down)"
if [[ "$BROWSER" == 1 ]]; then
  URL="http://127.0.0.1:$PORT/?token=$TOKEN"
  if command -v xdg-open >/dev/null 2>&1; then xdg-open "$URL" >/dev/null 2>&1 || true
  elif command -v open >/dev/null 2>&1; then open "$URL" || true; fi
fi
echo "Sign a browser in: open http://127.0.0.1:$PORT/?token=<content of $DIR/token> once."

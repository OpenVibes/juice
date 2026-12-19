#!/bin/bash
# Copy the project to a server over SSH, build, run the tests inside the image, then (re)start it.
# Usage: server/deploy.sh [ssh-host]   (default: $JUICE_HOST_SSH or "my-server")
set -euo pipefail
cd "$(dirname "$0")/.."
HOST="${1:-${JUICE_HOST_SSH:-my-server}}"
DIR="${JUICE_DIR:-Desktop/juice}"
rsync -az --delete --exclude .git --exclude '.venv*' --exclude __pycache__ --exclude '*.egg-info' --exclude .pytest_cache \
  --exclude server/.env --exclude android/ --exclude macos/ --exclude site/ --exclude brand/ --exclude node_modules/ \
  --exclude tools/ --exclude dist/ --exclude .shots/ ./ "$HOST:$DIR/"
ssh "$HOST" bash -s -- "$DIR" "${JUICE_PORT:-8980}" <<'REMOTE'
set -euo pipefail
cd ~/"$1/server"; PORT="$2"
if [ -f .env ]; then set -a; . ./.env; set +a; fi
docker compose build -q
if ! docker run --rm --network none --entrypoint python juice-api -m pytest -q -p no:cacheprovider /src/tests > /tmp/juice-tests.log 2>&1; then
  tail -15 /tmp/juice-tests.log; echo "Tests failed, not restarting. See /tmp/juice-tests.log on the server."; exit 1
fi
tail -1 /tmp/juice-tests.log
docker compose up -d 2>&1 | tail -1
want=$(docker image inspect -f '{{.Id}}' juice-api); got=$(docker inspect -f '{{.Image}}' juice-api-1)
[ "$want" = "$got" ] || { echo "The running container isn't the new build."; exit 1; }
for _ in $(seq 1 20); do
  h=$(curl -fsS -m 3 "http://127.0.0.1:$PORT/api/v1/health" 2>/dev/null || true)
  case "$h" in *juice*) echo "$h"; exit 0;; esac
  sleep 2
done
echo "Juice isn't answering on port $PORT (got: $h). See: docker logs juice-api-1"; exit 1
REMOTE

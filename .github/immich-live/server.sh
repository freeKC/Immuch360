#!/usr/bin/env bash
# Starts the Immich server of tag $1 with the compose file and the example env of that tag (its database and Redis
# images), without the machine learning container, in folder $2, for the live test of the app (workflow
# immuch360-immich-live.yml). The database password is made here and masked; never printed.
#
# The images are pulled one service at a time before `up`, with retries on a registry rate limit or a network error
# only (ghcr.io answers "toomanyrequests" to the hosted runners at times), and `up` never pulls. Sourced by
# test_pull.sh, which tests pull_service against a stub docker.
set -euo pipefail

# pull_service SERVICE: `docker compose pull` of one service, up to IMMICH_LIVE_PULL_TRIES tries (8) with waits that
# double from IMMICH_LIVE_PULL_FIRST_WAIT seconds up to 240 s (15, 30, 60, 120, 240, 240, 240 s), and no more than
# IMMICH_LIVE_PULL_BUDGET seconds (1200) of waits for all the services together, so that the job stays within its
# 45 minutes. A retry-after of the registry is honoured when it is a whole number of seconds up to 600. Any other
# error fails at once. On 26 Dec the rate limit of ghcr.io lasted 8 minutes for one job.
pull_waited=0
pull_service() {
  local service="$1"
  local tries="${IMMICH_LIVE_PULL_TRIES:-8}" wait="${IMMICH_LIVE_PULL_FIRST_WAIT:-15}"
  local budget="${IMMICH_LIVE_PULL_BUDGET:-1200}"
  local try=1 out reason after pause note
  while true; do
    if out="$(docker compose pull --quiet "$service" 2>&1)"; then
      if [ -n "$out" ]; then printf '%s\n' "$out"; fi
      echo "pull of $service: done at try $try of $tries"
      return 0
    fi
    printf '%s\n' "$out"
    reason=""
    if printf '%s\n' "$out" | grep -qiE 'manifest unknown|denied|unauthorized|not found|no such service'; then
      : # an error that a retry cannot mend, even beside a rate limit
    elif printf '%s\n' "$out" | grep -qiE 'toomanyrequests|too many requests|\b429\b'; then
      reason="a rate limit"
    elif printf '%s\n' "$out" | grep -qiE 'TLS handshake timeout|i/o timeout|connection reset|Internal Server Error|Bad Gateway|Service Unavailable|Gateway Timeout|status:? 5[0-9][0-9]\b'; then
      reason="a network error"
    fi
    if [ -z "$reason" ]; then
      echo "pull of $service: failed at try $try, not a rate limit nor a network error: no retry" >&2
      return 1
    fi
    if [ "$try" -ge "$tries" ]; then
      echo "pull of $service: still $reason at try $try of $tries: giving up" >&2
      return 1
    fi
    after="$(printf '%s\n' "$out" | grep -oiE 'retry-after: *[0-9][^ ,;]*' | head -n 1 | grep -iE '^retry-after: *[0-9]+s?$' | grep -oE '[0-9]+' || true)"
    pause="$wait"
    note=""
    if [ -n "$after" ] && [ "$after" -ge 1 ] && [ "$after" -le 600 ] && [ "$after" -gt "$wait" ]; then
      pause="$after"
      note=" (the registry asks for $after s)"
    fi
    if [ $((pull_waited + pause)) -gt "$budget" ]; then
      echo "pull of $service: still $reason at try $try, and $pause s more would pass the $budget s of waits: giving up" >&2
      return 1
    fi
    try=$((try + 1))
    echo "pull try $try of $tries after $reason, waiting $pause s$note"
    sleep "$pause"
    pull_waited=$((pull_waited + pause))
    wait=$((wait * 2 > 240 ? 240 : wait * 2))
  done
}

if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  return 0
fi

tag="$1"
dir="$2"
mkdir -p "$dir"
cd "$dir"
curl -fsSL --retry 6 --retry-delay 15 "https://raw.githubusercontent.com/immich-app/immich/$tag/docker/docker-compose.yml" -o docker-compose.yml
curl -fsSL --retry 6 --retry-delay 15 "https://raw.githubusercontent.com/immich-app/immich/$tag/docker/example.env" -o example.env
pw="$(python3 -c 'import secrets, string; print("".join(secrets.choice(string.ascii_letters + string.digits) for _ in range(32)))')"
if [ "${GITHUB_ACTIONS:-}" = true ]; then
  echo "::add-mask::$pw"
fi
umask 077
grep -v -E '^(IMMICH_VERSION|DB_PASSWORD|UPLOAD_LOCATION|DB_DATA_LOCATION)=' example.env > .env
{
  echo "IMMICH_VERSION=$tag"
  echo "DB_PASSWORD=$pw"
  echo "UPLOAD_LOCATION=./library"
  echo "DB_DATA_LOCATION=./postgres"
} >> .env
umask 022
echo "compose file of $tag: services $(docker compose config --services | tr '\n' ' ')"
docker compose config --images
for service in immich-server redis database; do
  pull_service "$service"
done
docker compose up -d --pull never immich-server

#!/usr/bin/env bash
# Tests the image pull of server.sh (pull_service) without any registry: a stub `docker` first on PATH answers
# `docker compose pull` with the real rate limit text of ghcr.io a given number of times, or with "manifest unknown",
# then succeeds. The waits are shortened by IMMICH_LIVE_PULL_FIRST_WAIT. Run by the workflow
# immuch360-immich-live.yml before the live jobs; plain shell, runs anywhere.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
mkdir -p "$work/bin"
cat > "$work/bin/docker" <<'STUB'
#!/usr/bin/env bash
# Stub docker: counts its calls in $STUB_STATE, fails the first $STUB_FAILS calls with $STUB_ERROR, then succeeds.
n=$(( $(cat "$STUB_STATE" 2>/dev/null || echo 0) + 1 ))
echo "$n" > "$STUB_STATE"
echo "docker $*" >> "$STUB_STATE.calls"
if [ "$n" -le "$STUB_FAILS" ]; then
  echo "$STUB_ERROR" >&2
  exit 1
fi
exit 0
STUB
chmod +x "$work/bin/docker"
# shellcheck source=server.sh
source "$here/server.sh"
set +e
failed=0

# check NAME CONDITION...: prints ok or FAIL for one expectation.
check() {
  local name="$1"
  shift
  if "$@"; then echo "ok: $name"; else echo "FAIL: $name"; failed=1; fi
}

# run_case NAME FAILS ERROR FIRST_WAIT [BUDGET]: runs pull_service redis against the stub; leaves its output in $work/NAME.out,
# its status in $status and the stub's call count in $calls.
run_case() {
  local name="$1"
  export STUB_STATE="$work/$name.state" STUB_FAILS="$2" STUB_ERROR="$3" IMMICH_LIVE_PULL_FIRST_WAIT="$4"
  export IMMICH_LIVE_PULL_BUDGET="${5:-1200}"
  pull_waited=0
  PATH="$work/bin:$PATH" pull_service redis > "$work/$name.out" 2>&1
  status=$?
  calls="$(cat "$STUB_STATE" 2>/dev/null || echo 0)"
  echo "--- $name: status $status, $calls docker calls"
  cat "$work/$name.out"
}

rate='toomanyrequests: retry-after: 427.663µs, allowed: 44000/minute'

run_case rate_twice 2 "Error response from daemon: $rate" 1
check "two rate limits then a success: status 0" [ "$status" -eq 0 ]
check "two rate limits then a success: 3 docker calls" [ "$calls" -eq 3 ]
check "first wait logged" grep -qx 'pull try 2 of 8 after a rate limit, waiting 1 s' "$work/rate_twice.out"
check "second wait doubled" grep -qx 'pull try 3 of 8 after a rate limit, waiting 2 s' "$work/rate_twice.out"
check "the microsecond retry-after is not taken as seconds" [ "$(grep -c 'waiting' "$work/rate_twice.out")" -eq 2 ]
check "the stub saw docker compose pull --quiet redis" grep -qx 'docker compose pull --quiet redis' "$work/rate_twice.state.calls"

run_case manifest 2 'Error response from daemon: manifest unknown' 1
check "manifest unknown: status not 0" [ "$status" -ne 0 ]
check "manifest unknown: 1 docker call, no retry" [ "$calls" -eq 1 ]
check "manifest unknown: no wait" bash -c '! grep -q waiting "$1"' _ "$work/manifest.out"

run_case tls 1 'Get "https://ghcr.io/v2/": net/http: TLS handshake timeout' 0
check "TLS handshake timeout: retried, status 0" [ "$status" -eq 0 ]
check "TLS handshake timeout: 2 docker calls" [ "$calls" -eq 2 ]
check "TLS handshake timeout: logged as a network error" grep -qx 'pull try 2 of 8 after a network error, waiting 0 s' "$work/tls.out"

run_case always 99 "$rate" 0
check "rate limit at every try: status not 0" [ "$status" -ne 0 ]
check "rate limit at every try: 8 docker calls" [ "$calls" -eq 8 ]

run_case budget 99 "$rate" 1 2
check "the budget of waits: status not 0" [ "$status" -ne 0 ]
check "the budget of waits: 1 s waited, then 2 s more refused, 2 docker calls" [ "$calls" -eq 2 ]
check "the budget of waits: logged" grep -q 'would pass the 2 s of waits: giving up' "$work/budget.out"

run_case seconds 1 'toomanyrequests: retry-after: 3s' 1
check "a retry-after in whole seconds is honoured" grep -qx 'pull try 2 of 8 after a rate limit, waiting 3 s (the registry asks for 3 s)' "$work/seconds.out"

echo "work folder: $work"
if [ "$failed" -ne 0 ]; then
  echo "test_pull.sh: FAILED"
  exit 1
fi
echo "test_pull.sh: all checks passed"

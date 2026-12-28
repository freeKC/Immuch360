#!/bin/bash
# Sends a signed file of Immuch360 Desktop for macOS (the ZIP of the app, or the DMG) to Apple's notary service with
# the App Store Connect API key of the project, waits for its answer, and prints the log of the service. Run by the
# sign-macos job of immuch360-desktop-release.yml when the three secrets of the key exist; the key ID and the issuer
# come from the environment (APPLE_NOTARY_KEY_ID, APPLE_NOTARY_ISSUER_ID), the private key from a file of the runner's
# temporary folder. The ticket is stapled by the job afterwards.
#
#   notarize.sh FILE KEY_FILE NAME
#
# NAME names the answer and the log, NAME.json and NAME-log.json beside KEY_FILE. Exit 1 when the service does not
# answer Accepted.
set -eu
file=$1
key=$2
name=$3
folder=$(dirname "$key")
status=0
xcrun notarytool submit "$file" --key "$key" --key-id "$APPLE_NOTARY_KEY_ID" --issuer "$APPLE_NOTARY_ISSUER_ID" \
  --wait --timeout 60m --output-format json > "$folder/$name.json" || status=$?
cat "$folder/$name.json"
echo
# The id and the status of the submission, "none none" when notarytool gave no JSON (a refused key, no network)
read -r id state < <(python3 -c 'import json, sys
try:
    answer = json.load(open(sys.argv[1]))
except (OSError, ValueError):
    answer = {}
print(answer.get("id") or "none", answer.get("status") or "none")' "$folder/$name.json")
echo "$(basename "$file"): submission $id, $state (notarytool exit $status)"
if [ "$id" != none ]; then
  xcrun notarytool log "$id" --key "$key" --key-id "$APPLE_NOTARY_KEY_ID" --issuer "$APPLE_NOTARY_ISSUER_ID" \
    "$folder/$name-log.json" && cat "$folder/$name-log.json" || echo "no log of the notary service"
fi
if [ "$state" != Accepted ]; then
  echo "::error::the notary service answered $state for $(basename "$file")"
  exit 1
fi

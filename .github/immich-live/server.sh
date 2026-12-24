#!/usr/bin/env bash
# Starts the Immich server of tag $1 with the compose file and the example env of that tag (its database and Redis
# images), without the machine learning container, in folder $2, for the live test of the app (workflow
# immuch360-immich-live.yml). The database password is made here and masked; never printed.
set -euo pipefail
tag="$1"
dir="$2"
mkdir -p "$dir"
cd "$dir"
curl -fsSL --retry 3 "https://raw.githubusercontent.com/immich-app/immich/$tag/docker/docker-compose.yml" -o docker-compose.yml
curl -fsSL --retry 3 "https://raw.githubusercontent.com/immich-app/immich/$tag/docker/example.env" -o example.env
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
docker compose pull --quiet immich-server redis database
docker compose up -d immich-server

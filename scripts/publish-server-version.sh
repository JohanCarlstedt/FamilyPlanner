#!/usr/bin/env bash
# Tells the family's server which build is the latest, so every installed
# app offers it (GET /v1/app/version, docs/releasing.md).
#
#   scripts/publish-server-version.sh ios|android <build> <version> [--dry-run]
#
# Sets APP_LATEST_<PLATFORM>_BUILD and _VERSION in the server's infra/.env
# (changing the line or adding it) and restarts the api, over one ssh
# connection to FAMILY_SERVER (default family@2.29.40.14) and the directory
# FAMILY_SERVER_DIR (default family, as scripts/deploy.sh). Run by
# scripts/ios-testflight.sh and scripts/play-release.sh right after an
# upload succeeds: a build announced before it can be installed sends
# people to a store that does not have it. The same as Smart Trainer's.
set -euo pipefail

platform="${1:?ios or android}"
build="${2:?build number}"
version="${3:?version}"
dry_run="${4:-}"
case "$platform" in
  ios) prefix=APP_LATEST_IOS ;;
  android) prefix=APP_LATEST_ANDROID ;;
  *) echo "Platform must be ios or android, not '$platform'" >&2; exit 2 ;;
esac
[[ "$build" =~ ^[0-9]+$ && "$version" =~ ^[0-9][0-9.]*$ ]] \
  || { echo "Not a build '$build' or version '$version'" >&2; exit 2; }

server="${FAMILY_SERVER:-family@2.29.40.14}"
server_dir="${FAMILY_SERVER_DIR:-family}"

remote="$(cat <<'REMOTE'
set -eu
cd "$1/infra"
test -f .env || { echo "No .env in $1/infra" >&2; exit 3; }
set_var() { if grep -q "^$1=" .env; then sed -i.bak "s|^$1=.*|$1=$2|" .env && rm -f .env.bak; else printf '%s=%s\n' "$1" "$2" >> .env; fi; }
set_var "$2_BUILD" "$3"
set_var "$2_VERSION" "$4"
docker compose up -d api
REMOTE
)"
args="$(printf '%q ' "$server_dir" "$prefix" "$build" "$version")"

if [[ "$dry_run" == --dry-run ]]; then
  echo "Dry run: ssh $server bash -s -- $args"
  echo "  ${prefix}_BUILD=$build and ${prefix}_VERSION=$version in $server_dir/infra/.env, then docker compose up -d api"
  exit 0
fi

echo "Setting ${prefix}_BUILD=$build and ${prefix}_VERSION=$version on $server"
# The remote script arrives on stdin, so nothing in it may read stdin.
ssh "$server" "bash -s -- $args" <<<"$remote"

#!/usr/bin/env bash
# Builds the Android app against the server and uploads it to Google Play
# (internal testing), then tells the server it is the latest Android build.
#
#   scripts/play-release.sh https://family.example.com [--draft] [--dry-run]
#
# Version and build number come from app/apps/family/pubspec.yaml, the
# release notes from release-notes/<build>-play.txt. Signed with the upload
# key (android/key.properties), uploaded with the service account in
# secrets/play-service-account.json (scripts/play_release.py). --draft
# leaves the release as a draft in Play Console instead of rolling it out,
# and then the server is not told (the draft reaches no tester yet).
# SKIP_SERVER_VERSION=1 leaves the server alone. --dry-run builds and
# uploads nothing and shows what would be set on the server.
# The same as Smart Trainer's scripts/play-release.sh.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
app="$here/app/apps/family"

api="${1:-}"
[[ "$api" == https://* ]] || { echo "Usage: $0 https://<server> [--draft] [--dry-run]" >&2; exit 2; }
shift
server_version=yes
[[ -n "${SKIP_SERVER_VERSION:-}" ]] && server_version=no
dry_run=""
upload_args=()
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=1 ;;
    --draft) upload_args+=("$arg"); server_version=no ;;
    *) echo "Unknown option $arg" >&2; exit 2 ;;
  esac
done

version="$(sed -n 's/^version: \([0-9.]*\)+.*/\1/p' "$app/pubspec.yaml")"
build="$(sed -n 's/^version: .*+\([0-9]*\).*/\1/p' "$app/pubspec.yaml")"
notes="$here/release-notes/$build-play.txt"
[[ -f "$notes" ]] || echo "No $notes: the release goes up without notes." >&2

if [[ -n "$dry_run" ]]; then
  echo "Dry run: would build and upload $version ($build) for $api."
  [[ "$server_version" == yes ]] && "$here/scripts/publish-server-version.sh" android "$build" "$version" --dry-run
  exit 0
fi

cd "$app"
python3 tool/whats_new.py
flutter build appbundle --release --flavor prod --dart-define=API_BASE_URL="$api"
aab="$app/build/app/outputs/bundle/prodRelease/app-prod-release.aab"

cd "$here"
uv run -q --no-project --with google-auth --with requests python -I scripts/play_release.py upload \
  "$aab" "$version ($build)" "$notes" ${upload_args[@]+"${upload_args[@]}"}

if [[ "$server_version" == yes ]]; then
  "$here/scripts/publish-server-version.sh" android "$build" "$version" \
    || echo "The server did not get the new version. Run scripts/publish-server-version.sh android $build $version" >&2
fi

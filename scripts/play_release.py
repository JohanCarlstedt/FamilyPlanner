"""Uploads an AAB to Google Play and puts it on a testing track (default: internal testing).

Uses the service account in secrets/play-service-account.json (gitignored), which needs the
permission "Release to testing tracks" for Family Planner in Play Console (Users and
permissions). Never prints the key. The same as Smart Trainer's scripts/play_release.py.

    uv run --no-project --with google-auth --with requests python -I scripts/play_release.py check
    uv run --no-project --with google-auth --with requests python -I scripts/play_release.py \
        upload app-prod-release.aab "0.9.0 (47)" release-notes/47-play.txt [--track internal] [--draft]

`check` opens an edit, reads the tracks and throws the edit away: nothing is published.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

import requests
from google.auth.transport.requests import Request
from google.oauth2 import service_account

ROOT = Path(__file__).resolve().parent.parent
KEY = ROOT / "secrets" / "play-service-account.json"
PACKAGE = "io.github.johancarlstedt.family"
API = f"https://androidpublisher.googleapis.com/androidpublisher/v3/applications/{PACKAGE}"
UPLOAD = f"https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications/{PACKAGE}"


def session() -> requests.Session:
    if not KEY.exists():
        sys.exit(f"No {KEY.relative_to(ROOT)}: see docs/releasing.md for the service account.")
    creds = service_account.Credentials.from_service_account_file(
        str(KEY), scopes=["https://www.googleapis.com/auth/androidpublisher"])
    creds.refresh(Request())
    s = requests.Session()
    s.headers["Authorization"] = f"Bearer {creds.token}"
    return s


def ok(r: requests.Response, what: str) -> dict:
    if r.status_code >= 300:
        sys.exit(f"{what}: {r.status_code} {r.text[:500]}")
    return r.json() if r.text else {}


def notes(path: Path | None) -> list[dict]:
    """<en-GB>…</en-GB><sv-SE>…</sv-SE>, as release-notes/<build>-play.txt is written."""
    if path is None or not path.exists():
        return []
    text = path.read_text(encoding="utf-8")
    return [{"language": lang, "text": body.strip()}
            for lang, body in re.findall(r"<([a-z]{2}-[A-Z]{2})>(.*?)</\1>", text, re.S)]


def check(s: requests.Session) -> None:
    edit = ok(s.post(f"{API}/edits"), "open an edit")["id"]
    tracks = ok(s.get(f"{API}/edits/{edit}/tracks"), "read the tracks").get("tracks", [])
    s.delete(f"{API}/edits/{edit}")
    for t in tracks:
        codes = [c for r in t.get("releases", []) for c in r.get("versionCodes", [])]
        print(f"{t['track']}: version codes {codes}")
    print("The permission works.")


def upload(s: requests.Session, aab: Path, name: str, notes_file: Path | None, track: str, draft: bool) -> None:
    edit = ok(s.post(f"{API}/edits"), "open an edit")["id"]
    with aab.open("rb") as f:
        bundle = ok(s.post(f"{UPLOAD}/edits/{edit}/bundles", params={"uploadType": "media"},
                           headers={"Content-Type": "application/octet-stream"}, data=f, timeout=900),
                    "upload the AAB")
    code = bundle["versionCode"]
    release = {"name": name, "versionCodes": [str(code)], "status": "draft" if draft else "completed"}
    if release_notes := notes(notes_file):
        release["releaseNotes"] = release_notes
    ok(s.put(f"{API}/edits/{edit}/tracks/{track}", json={"track": track, "releases": [release]}),
       "update the track")
    ok(s.post(f"{API}/edits/{edit}:commit"), "commit the edit")
    print(f"Uploaded: version code {code} ({name}) to {track}{' as a draft' if draft else ', rolled out'}.")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("check")
    up = sub.add_parser("upload")
    up.add_argument("aab", type=Path)
    up.add_argument("name")
    up.add_argument("notes", type=Path, nargs="?")
    up.add_argument("--track", default="internal")
    up.add_argument("--draft", action="store_true")
    args = ap.parse_args()
    s = session()
    if args.cmd == "check":
        check(s)
    else:
        upload(s, args.aab, args.name, args.notes, args.track, args.draft)
    return 0


if __name__ == "__main__":
    sys.exit(main())

# Releasing a new version

What happens, in order, from a merged change to every phone in the family
running it, and how the phones hear about it. The same scheme as the Smart
Trainer app. Store details are in `docs/play-store.md` and
`docs/ios-devices.md`; this is the sequence.

## 1. Number and notes

- Bump `version:` in `app/apps/family/pubspec.yaml`. The number after `+`
  must go up by one every release: Play and App Store Connect refuse a
  number they have seen.
- Write `release-notes/<build>.json` (`en-GB` and `sv`) and
  `release-notes/<build>-play.txt` (`<en-GB>…</en-GB><sv-SE>…</sv-SE>`).
  Play caps each language at 500 characters.
- `python3 tool/whats_new.py` from `app/apps/family` bundles the notes
  shown once in the app after it updates (both scripts run it too).

## 2. Build, upload, announce

```bash
scripts/play-release.sh https://<server>          # Android → Play internal testing
scripts/ios-testflight.sh https://<server> <build> # iOS → TestFlight
```

Each builds, uploads, and only once the upload has succeeded tells the
server this is the latest build for its platform
(`scripts/publish-server-version.sh`: `APP_LATEST_{IOS,ANDROID}_{BUILD,VERSION}`
in the server's `family/infra/.env`, then `docker compose up -d api`, over
ssh to `family@2.29.40.14`). A build announced before it can be installed
would send people to a store that does not have it; that is why this is
part of the upload and not of deploying.

`--dry-run` on the Play script shows what it would do; `--draft` uploads a
draft and announces nothing. `SKIP_SERVER_VERSION=1` leaves the server
alone for either.

- **Play** needs the service account in `secrets/play-service-account.json`
  with "Release to testing tracks" for Family Planner (Play Console → Users
  and permissions). Without it the upload stops; upload the AAB by hand and
  run `scripts/publish-server-version.sh android <build> <version>`.
- **App Store Connect** uploads with the key in `secrets/appstore.env`, by
  Apple id (`ASC_APPLE_ID`, default Family Planner Pro's). If it answers
  `REQUIRED_AGREEMENTS_MISSING_OR_EXPIRED`, Apple wants an updated
  agreement accepted by the account holder first, and it can take a few
  minutes after that to reach uploads.

Children's devices can't use TestFlight or Play testing (under 13), so
they are installed from the Mac: `scripts/ios-device.sh <udid> <server>`
by cable, and `adb install -r` for an Android phone.

## 3. What the phones see

`GET /v1/app/version` (anonymous; `AppVersionEndpoints`) answers the
latest and minimum build per platform with the link to TestFlight or Play.
Build numbers and links only, nothing about any family, so invariant 1 is
untouched. The app (`common/app_update.dart`, rules in domain
`release_check.dart`):

- asks at the first sync after a start, then hourly, and keeps the answer,
  so the card shows offline too;
- **Today** shows a discreet card, "New version available: 0.9.0 (47)",
  with Update, dismissable until the next build;
- below `APP_MIN_*_BUILD` the card is a warning that cannot be dismissed;
- **About** has the same and "Check for a new version", which asks now;
- **Update** opens TestFlight or Google Play. A phone installed from the
  Mac (`family/install` channel: Android's installer package, or on iOS an
  embedded provisioning profile) gets a sentence saying a parent installs
  it instead, since no store has its next build.

Setting a minimum by hand: `APP_MIN_IOS_BUILD` / `APP_MIN_ANDROID_BUILD` in
the server's `infra/.env`, then `docker compose up -d api`.

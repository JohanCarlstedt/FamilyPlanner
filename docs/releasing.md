# Releasing a new version

What happens, in order, from a merged change to every phone in the family
running it. The store details are in `docs/play-store.md` and
`docs/ios-devices.md`; this is the sequence.

## 1. Number and notes

- Bump `version:` in `app/apps/family/pubspec.yaml`. The number after `+`
  must go up by one every release: Play and App Store Connect refuse a
  number they have seen.
- Write `release-notes/<build>.json` (`en-GB` and `sv`) and
  `release-notes/<build>-play.txt`. Play caps each language at 500
  characters.
- Run `python3 tool/whats_new.py` from `app/apps/family`. It writes
  `assets/whats_new.json` (shown once in the app after the update) and
  `infra/site/latest.json` (the release the server announces, below).

## 2. Build and upload

```bash
cd app/apps/family
flutter build appbundle --release --flavor prod --dart-define=API_BASE_URL=https://<server>
scripts/ios-testflight.sh https://<server> <build>    # from the repo root
```

The AAB goes to Play Console → Testing → Internal testing by hand; there
is no upload key for the Play API yet. The iOS script uploads by itself
with the App Store Connect key in `secrets/appstore.env`. If App Store
Connect answers `REQUIRED_AGREEMENTS_MISSING_OR_EXPIRED`, Apple wants an
updated agreement accepted by the account holder before anything uploads.

Children's devices can't use TestFlight or Play testing (under 13), so
they are installed from the Mac: `scripts/ios-device.sh <udid> <server>`
by cable, and `adb install -r` for an Android phone.

## 3. Announce it

```bash
scripts/deploy.sh <user@host>
```

This sends `infra/`, and with it `infra/site/latest.json`, which Caddy
serves at `/app/latest.json`. Every installed app reads it on opening and
on About:

- **Opening the app** shows the new version and its notes once, then
  again a day later if it is still not installed (`UpdateOffer` in domain).
- **About** always says whether this is the latest version, with a
  button to check again.
- **The button** goes where this install gets its updates: Google Play,
  TestFlight or the App Store. A phone installed from the Mac gets a
  sentence saying a parent has to install it (`family/install` channel:
  Android's installer package; on iOS, an embedded provisioning profile
  means installed from Xcode).

Deploy only after the builds are available in the stores, or the button
opens a store that does not have the new version yet. The file holds
build numbers and release notes, nothing about any family, so it stays
outside invariant 1.

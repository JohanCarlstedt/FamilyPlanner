# Family App

A family organiser for iPhone, iPad and Android. Flutter client, .NET backend,
PostgreSQL. End-to-end encrypted: **the server cannot read family content.**

## Read these before changing anything structural

- `docs/family-app-spec.md` — product model, entities, permission rules
- `docs/family-app-architecture.md` — stack, sync, hosting, release
- `docs/family-app-crypto-design.md` — envelope format, key hierarchy, lifecycles

These documents are the source of truth for *why*. When code and documents
disagree, one of them is wrong — say which, don't silently pick.

## Layout

```
backend/src/Family.Api/     ASP.NET Core, EF Core, Postgres
app/                        Melos monorepo (architecture doc §4 "Project layout")
  packages/domain/          Pure Dart. No Flutter, no IO. Golden tests live here
  packages/crypto/          Rust + flutter_rust_bridge bindings. Envelope only so far
  packages/data/            Payloads, encrypted Drift store, command queue, sync
  packages/ui_kit/          Design tokens, shared components (not yet built)
  apps/family/              The Flutter app. Shell and placeholder screens only
  apps/ios_native/          Notification service extension, WidgetKit widget
  apps/android_native/      Glance widget, geofence service
docs/                       Design documents
infra/                      Compose files, deploy config, CI
scripts/                    Dev tooling
secrets/                    Gitignored. Keystore, local credentials
```

The architecture doc shows `packages/` and `apps/` at the repo root; here they
sit under `app/` so the backend and client stay side by side. Same structure,
one level down.

## Invariants — do not break these without saying so explicitly

1. **The server never sees plaintext content.** Objects are opaque `Envelope`
   byte arrays plus routing metadata (kind, scope, sequence, version). If a
   change adds a server-side field holding a title, name, note or list item,
   stop and flag it — that is an architecture change, not an implementation
   detail.

2. **The domain package never imports Flutter.** It must stay runnable under
   plain `dart test` in milliseconds.

3. **Encrypted payloads are additive only.** Fields are never removed,
   repurposed, or retyped, and unknown fields are preserved on rewrite. There is
   no migration path for data the server cannot read.

4. **Recurrence expands in wall-clock local time plus an IANA zone**, never in
   UTC. The golden tests encode this. If one fails, fix the code.

5. **Offline writes are commands, not row state.** Idempotent on
   `(DeviceId, ClientCommandId)`. The allowlist in `CommandEndpoints.Allowed` is
   deliberately short — adding to it is a decision worth stating.

6. **Cancelling an occurrence must cancel its scheduled wakes and prep actions
   in the same transaction.** This is the failure that destroys trust in every
   other reminder.

## Commands

```bash
# backend — dev Postgres is on port 5433, either Docker or a native install
cd backend && docker compose up -d        # or once, natively: psql -p 5433 -U postgres -f scripts/dev-db-setup.sql
dotnet tool restore
dotnet run --project backend/src/Family.Api   # launchSettings: Development, port 5080
dotnet ef migrations add <Name> --project backend/src/Family.Api

# end-to-end smoke test against the running API — run after any backend change
# (pwsh is a .NET global tool here: dotnet tool install --global PowerShell)
pwsh scripts/smoke-test.ps1 -BaseUrl http://localhost:5080
dotnet test backend/tests/Family.Api.Tests

# domain tests — run these constantly, they are fast
cd app/packages/domain && dart test

# app workspace — run from app/. `flutter pub get` resolves every package at once
dart run melos run analyze
dart run melos run test:app
cd app/apps/family && flutter run --flavor dev   # Android needs a flavour: dev or prod
# Android builds the Rust core through cargokit, which runs cargo from
# Gradle's environment, not a login shell: without
# ~/.rustup/toolchains/stable-aarch64-apple-darwin/bin on PATH it fails
# with "could not execute process `rustc -vV` (never executed)", which
# reads like a broken toolchain and is only a missing PATH. Same fix the
# iOS pod needs.
# The app talks to API_BASE_URL (default http://10.0.2.2:5080, the host as seen
# from the emulator). For a phone, run the API on all interfaces and pass the
# Mac's LAN address:
#   dotnet run --project backend/src/Family.Api --urls http://0.0.0.0:5080
#   flutter run --flavor dev --dart-define=API_BASE_URL=http://<mac-ip>:5080
# Pairing flow against a live backend (the on-device suite includes it):
#   flutter test integration_test --flavor dev -d <emulator> --dart-define=API_BASE_URL=http://10.0.2.2:5080
# The on-device suite reinstalls Family Dev and clears its stored identity, so
# run it on the emulator, not on a phone whose dev install you want to keep.

# Firebase (project family-planner-a5bad), push only. Both config files are
# gitignored. The app's client config:
#   firebase apps:sdkconfig ANDROID 1:310433897193:android:e2882e1163517f87d5ee78 \
#     --project family-planner-a5bad -o app/apps/family/android/app/google-services.json
# The backend sends through FCM when secrets/firebase-service-account.json
# exists (a service-account key from the console), and only logs otherwise.

# crypto core — Rust tests, then the bridge on a real device or emulator
cd app/packages/crypto/rust && cargo test && cargo clippy --all-targets -- -D warnings
cd app/packages/crypto && flutter_rust_bridge_codegen generate   # after changing rust/src/api
cd app/packages/crypto/rust && cargo build   # then: packages/data's host tests load target/debug
cd app/apps/family && flutter test integration_test --flavor dev -d <device>
```

## Conventions

- C#: file-scoped namespaces, records for DTOs, minimal APIs over controllers.
- Dart: `lints/recommended`, no `print`, prefer final locals.
- Naming follows the spec's glossary: `member`, `action` (not task), `person`,
  `place`, `occurrence`. Swedish domain terms (lov, vecka, namnsdag) appear in
  the UI layer only, never in code identifiers.
- Migrations are expand-contract. Never destructive in the same release as the
  code needing it — old clients are still calling.

## Current state

Working: backend sync and command endpoints, key directory, contentless wake
scheduling, recurrence expansion with its golden suite. Flutter app scaffold:
Riverpod, go_router, adaptive shell (bottom nav / rail by width), placeholder
screens, Android dev/prod flavours with release signing from key.properties.
Application ID `io.github.johancarlstedt.family` — permanent, don't change it.

Crypto core: the v1 envelope (crypto doc §4.1), device identity (§2.1), signed
HPKE group key grants (§3.1) and QR pairing with admissions and endorsements
(§7.1), in Rust with test vectors, bridged to Dart.
Dart holds opaque `Device` and `Keyring` handles; group key bytes never cross the
bridge, and a keyring is persisted as grants to the device itself. The formats
are pinned by `rust/test-vectors/*.json` and checked by from-scratch Python
verifiers beside them; if a vector test fails, the wire format changed, which
needs a new `v`, not a new expected value. After editing the vectors, run
`generate_dart_vectors.py` to refresh the on-device test.

Backend: pairing relay for admissions and endorsements (crypto doc §7.1).
Anonymous access is by exact method and path (health, create family) plus the
pairing mailbox; everything else needs a request signed by the device's own
Ed25519 key (crypto doc §2.2; vector `request-v1.json`, checked by Rust,
Python and `backend/tests`). Only a parent's device can add
members or register devices, and the key directory answers only for the
caller's own family.

The device secret lives in `DeviceVault` (Keystore / Keychain via
flutter_secure_storage, crypto doc §2.1). Its reset-on-error default is off on
purpose, and Android shared preferences are excluded from backup; keep both.

App: first-run onboarding (create a family with your name, or join by showing
a QR code), More → Add a device (scan, naming a new member), Today → New
event, the Week agenda (Mine / Family scope, member chips, ISO weeks), and
event detail with edit and delete. Changes to a repeating event ask for a
scope: one occurrence (an `EventException` object, kind 15, with a
deterministic id per occurrence), this one and all after it (the series ends
before it and a new one starts), or the whole series.

Reminders (spec §8 `event_reminder`, per event): each device plans its own
member's week ahead (`ReminderPlanner`, domain) and registers bare
`(time, reference)` wakes; references are HMACs under a device-local key. The
server pushes a data-only FCM message at that time; the device syncs, checks
the reminder is still owed and writes the notification itself. Invariant 6
holds through that check: a cancelled occurrence's wake shows nothing, and
the device cancels the wake as soon as it syncs the cancellation. Android
only; iOS push needs APNs and a paid account.

The planner also applies spec §8's default rules (departure and prep for the
driver, prep for a child going, 18:00 the day before an appointment, every
parent 24 h before a child's event with no one responsible), quiet hours
(prep moves to the evening before, departures arrive silently), 10-minute
batching and the morning summary; settings are one encrypted object keyed by
the family id. Change notifications: after applying a device's commands the
server schedules one debounced `sync` wake per other device (5 min, capped at
15); the device diffs against its last announced snapshot. Every payload
carries `editedBy` (the member), stamped by the store inside the envelope, so
nobody hears about their own edit.

Leaving the family (`pairing/unbind.dart`): a device can take itself out —
More > Trusted devices, on the row for this device — which revokes it
server-side if it can, forgets the identity (`DeviceVault.forget`) and
deletes the cache and queue files. Unsent edits go with it. The same wipe
runs when a sync finds this device revoked: `refreshTrust` throws
`DeviceRevoked` when asked to (`noticeOwnRevocation`), and only the
ordinary sync asks — recovery runs `refreshTrust` as the recovery kit,
which is revoked on purpose, so noticing there would break recovery.
Before this, a removed phone carried on showing its decrypted cache with
nothing on screen to say it had been removed.

Key rotation (crypto doc §7 "Removing a device, as built"): More > Trusted
devices lets a parent remove a device; the server revokes it and the removing
device moves every group that device could read (`all`, `adults`, the
helper groups it shared, the wishlist observers groups it was in) to the
next epoch without it, granting each only to devices whose member belongs
in that group — a helper's phone is trusted but is not in `all` — then
rewraps recent objects. Seal to `keyring.latestEpoch`, never
to a fixed epoch.

Helpers (crypto doc "Helpers, as built"): Add a device > A helper pairs a
babysitter for chosen children until a time; the store adds their group to
what concerns those children, and sync winds them up when the time's over.
Audiences live in FamilyStore._groupsFor: add a kind there when adding one.

Chat (crypto doc §7.2): the family thread is one MLS group (OpenMLS in the
Rust core) of every parent and child device; helpers aren't in it. The
backend is a thin delivery service (key packages, one commit per epoch,
opaque relay, chat wakes). MLS state and decrypted messages live in the
precious queue database, never the cache: they can't be refetched. Parent
devices keep the thread's members in step on sync; only trusted devices are
ever added. Direct and group conversations are their own MLS groups
(a direct one keyed on the sorted pair, hashed); their name and
participants travel inside the group as a `meta` message, sent again
whenever devices are added. Supervision is key membership: the settings'
`superviseMessagesUpTo` tier puts every parent's devices in a thread with a
child at or below it (`ConversationAudience`), any device in the thread
reconciles it on sync, and a `readers` message announces each change. The
delivery service refuses a message sent at a stale epoch; the sender
catches up and resends.

**Key packages are the thing that breaks chat, and they break it
silently.** A device joins a conversation only by consuming one of its
key packages, and `_reconcile` claims before it knows its commit will
win its epoch — so every lost race used to burn what it claimed. Seen
live: 108 off one phone in an hour, four of six devices at zero, after
which new conversations left those people out without a word to anyone.
Claims are now returned (`/v1/mls/key-packages/release`, matched on the
bytes the claim handed back). The floor is 20 and the batch 50, because
this buffer is spent by *other* people's devices and refilled only by
its owner's, while that app is open — it has to cover whatever happens
between two openings. When chat "doesn't arrive", look at spare key
packages per device before anything else.

Trust reaches each phone on its own, so for a while phones disagree
about who is trusted, and two things broke on that. Removing: `reconcile`
used to take out everyone not in this phone's list, so two parents'
phones took turns throwing a device out and putting it back. Now only
devices named in `remove` go (`ChatDevices.outside`: revoked, recovery,
kitchen, helpers, or known members who aren't readers), never one merely
not trusted *yet*. Missing a commit: a phone refuses a commit adding a
device it doesn't trust, and MLS can't skip one, so that phone was stuck
an epoch behind for good (every message unreadable, every send refused;
113 key-package claims an hour off one iPhone). A phone now notices
(a refused commit, or any message from a later epoch than its own),
forgets the group and posts a bodiless `rejoin`
(`/v1/mls/groups/{id}/rejoin`); the next device in the group that trusts
it removes and re-adds it (`letBackIn`, run by *every* device's sync, not
only whoever looks after the group: a sharer out of step with its own
location group is the one device that can't). Messages sent in between
stay unreadable there. Diagnosing on the server: `docker compose exec -T`
inside `ssh host 'bash -s' < script` eats the rest of the script from
stdin; give it `< /dev/null`.

The thread screen must never render a notice *instead of* the message
list: it did, whenever this device was not currently in the group, so
messages already received and decrypted sat invisible while the
conversation list showed them. History always shows; the notice sits
above it and sending is what gets disabled.

Location (spec §7, latest only, no trail): each sharer has an MLS location
group (their devices plus `viewersOf` their `LocationShare`, kind 27,
sealed to all). Positions are cut to their precision on the sharer's phone
(`reducePosition`; place only carries no coordinates), sent to the
`position` slot, which the server keeps only the latest of and pushes to
nobody, and kept as one row per group on each phone. Shared while the app is
in use (`LocationReporter`); a parent's floor binds children at or below
the supervision tier, as for messages. Places carry a point and radius set
from a phone standing there; no geocoding provider. Map pictures come from
Google Maps (`google_maps_flutter`) when a key is configured and
OpenStreetMap (`osm_map.dart`, `flutter_map`) when none is; whichever
draws sees roughly the area viewed, and the privacy note names it.
Google's key is gitignored and per platform:
`app/apps/family/android/maps.properties` with `mapsApiKey=…` (read into a
manifest placeholder) and `app/apps/family/ios/Flutter/Maps.xcconfig` with
`MAPS_API_KEY=…` (through Info.plist's `MapsApiKey`, read in AppDelegate).
Without a key the Maps SDK kills the app the moment a map is built, so
both platforms answer `family/maps`'s `hasKey` over a method channel and
Google's map is drawn only when they say yes; otherwise the screen draws
OpenStreetMap's tiles (`osm_map.dart`, `flutter_map`), which need no key,
account or card. The privacy note names whichever one is drawing.
Plugins go through Swift Package Manager. The
map shows everyone at once or follows one person (`_focus`).
Background sharing is paid for in battery, so it is kept cheap on
purpose: the stream's own position is used as it is (a second
high-accuracy fix per wake was most of the cost), background accuracy
is balanced (about 100 m, Wi-Fi and cell first) with a 150 m distance
filter, reports are held to one a minute (`ReportPacer`; Android also
via `intervalDuration`), and the device list is cached for ten minutes.
Exact again whenever the app is open.

Today reads real content from packages/data: an encrypted cache and a
separate command queue (SQLite3 Multiple Ciphers), synced at start, after each
edit and every 30 s. Group keys are rebuilt from the server's grants at start,
so the app needs the network to open for now. The sample family is for widget
tests only.

Phone calendars (docs/calendars.md): the calendars the device already
syncs (Google, Outlook, iCloud, work), read with `device_calendar` and
imported through `FamilyStore.importFeed` as `phone/<calendar>`, so they
inherit stable ids, deleted-stays-deleted and disappearance meaning
cancelled. Chosen per device in device preferences, never synced —
another phone cannot see these accounts. `CalendarDetail.busy` shares the
time and hides title, place and notes. No OAuth anywhere, deliberately:
tokens would have to live on the server, and a server reading plaintext
events breaks invariant 1.

Weather (week view): MET Norway's free locationforecast, fetched by the
phone like a calendar feed, with a descriptive User-Agent as they ask.
The position is blurred to two decimals first (`blurForWeather`, about a
kilometre) and comes from this member's own latest shared position, else
the home place; no position, no weather, and nothing is asked of the
phone for a forecast. The body is kept for an hour in device preferences
and reused when offline. `parseForecast` (domain) turns it into days in
the family's zone; the week looks them up by `DateTime.utc` date, as
wall-clock dates travel everywhere here.

Integrations (docs/roadmap.md): calendar feeds are CalendarLink objects
(kind 17, sealed to adults). A parent's phone fetches the feed itself
(`CalendarFeeds`, run from SyncController) and `FamilyStore.importFeed`
writes events with id UUIDv5(link/uid) and a `source` nested field. The
server never sees a feed URL; keep it that way for new modules.

Food (spec §4): recipes (kind 6), shopping lists (7), one object per list
item (8) and menu meals (5), all sealed to `all`. Ingredient parsing,
Swedish units, the seed catalogue and merging live in domain
(`src/shopping/`); `FamilyStore.addToList` records each source's share so
`removeFromList` and `menuToList` can take exactly that share off again.
Recipe pages are fetched on the phone; only link, ingredients and the
family's notes are kept, never the site's method text.
A list's `kind` is food (absent, every list before) or things: shoes,
clothes, school and kit, grouped by `ThingCategory` (domain
`shopping/things.dart`, guessed from the name) instead of the aisle,
which stays `other` so an older app files them there. A thing carries
`for`, `size`, `neededBy`, `link` and `buyer`, and `ItemState.ordered`
(an older app reads it as needed). Sizes are a card on `MemberProfile`,
so they reach whoever the profile reaches, helpers and relatives
included; a new kind would have needed a server release. Voice sends
anything naming a member, or plainly a thing, to the first things list.

Object kinds (backend `ObjectKind`, data `ObjectKind`, same numbers): event 1,
place 2, action 3, person 4, meal 5, recipe 6, shopping list 7 and item 8,
homework 9, wishlist 10 and item 11, equipment set 12, settings 13, member
profile 14, event exception 15, helper grant 16, calendar link 17, meal
suggestion 18, poll 19, vote 20, action template 21, wishlist claim 22,
subject 23, absence 24, approval request 25. A new kind needs both enums
and a line in `FamilyStore._groupsFor`. Objects that belong together but
change separately (list items, votes, claims) are their own objects, so two
people never overwrite each other; ids derived with UUIDv5 make work any
device might do (planned actions, celebrations, feed events) idempotent.
Weekly homework (kind 29, `HomeworkTemplate` in domain, sealed to `all`):
a template with an EventSeries schedule plans one ordinary homework
object per week, each with its own state, the way action templates plan
chores. Ids derive from the occurrence, so two phones plan the same
Friday once, and `planHomeworkAhead` only ever creates — a week already
there may be half done or have sessions booked. The school's week plan is read
by `readWeekPlan` (domain) as the table it is — weekday columns, a row
per class, cells split where a new subject starts — and `readHomeworkLetter`
handles the prose kind. `WeekLetter` unzips the .docx, fetches a shared
link (SharePoint serves it to a browser user agent and 401s a script's,
which is why this first looked impossible), and reads a photo of the
whiteboard with ML Kit on the phone. All four routes end at the same
confirm screen: nothing is saved that nobody ticked. A link is saved per
child as kind 30, with the class row remembered beside it.
Saved passwords (kind 28, crypto doc §3 "Saved passwords, as built"):
the family's reach `passwords` (every member's own device, never a
helper's or the kitchen tablet's), a member's own reach
`passwords:{member}` (their devices alone). Both groups are made on first
use by `PairingService.ensurePasswordGroups` and granted like the
observers group; `saveCredential` refuses with `MissingPasswordKey` when
this device holds no key. Revealing or copying asks the phone to confirm
the person (`local_auth`) and the clipboard clears itself.

Wishlist claims are sealed to `wishlist:{owner}:observers` (crypto doc §3),
a group per owning member made on the first claim by any device but theirs,
so the owner's device holds no key for them; the query filter stays for
lists kept for someone who isn't a member.

Domain covers what can be proven: reminders (with absences), actions
planned from templates, homework slots, celebrations, polls, quick
capture, shopping (units, catalogue, merge, JSON-LD recipes), diet
conflicts, the weekly review. Start-up is logged as milestones
(`startup: … after N ms`); the Rust core is optimised in debug builds.

UI text lives in `app/apps/family/lib/l10n/app_{en,sv}.arb` (gen-l10n; read it
with `context.l10n`). Swedish on Swedish devices, British English otherwise;
add every new string to both files. Try Swedish on the emulator without
changing the system language:
`adb shell cmd locale set-app-locales io.github.johancarlstedt.family.dev --locales sv-SE`.

Wall-clock times travel as `DateTime.utc(y, m, d, h, min)` fields everywhere; a
local DateTime silently moves DST-gap times through the device's zone.

iOS (Xcode 27): builds with `flutter build ios --simulator --debug
--dart-define=API_BASE_URL=http://localhost:5081` (the Rust pod needs
`~/.rustup/toolchains/stable-aarch64-apple-darwin/bin` on PATH) (no flavours on iOS yet;
bundle id io.github.johancarlstedt.family). Xcode 27 has no Simulator.app:
boot with `xcrun simctl boot <udid>`. If a runtime shows but won't boot,
`xcrun simctl runtime match set iphoneos27.0 --default` and restart
CoreSimulatorService. Push on iOS needs APNs and a paid account; not wired.

This Mac has 8 GB: Colima runs with 2 GB, and a sluggish emulator usually needs
a cold restart (`adb emu kill`, then `emulator -avd Pixel_Android_36
-no-snapshot-load`) rather than code changes. Measure startup on a profile build.

Kitchen display (spec §11): More > Kitchen display, and a tablet paired as
`NewDeviceFor.kitchen` registers with platform `kitchen`, holds `all`
alone, is kept out of every chat and wishlist observers group by device
(not by member — it belongs to the parent who set it up), shares no
location, and is routed to /kitchen and nothing else. Panels are columns:
the display scrolls as a whole.

iOS signing and push (docs/ios-devices.md): the team id lives in
`ios/Flutter/Signing.xcconfig` (gitignored, example beside it), not the
project file. `pushSupported` is now "Firebase started here", so an
iPhone uses wakes once it has GoogleService-Info.plist and an APNs key
behind it, and schedules its own reminders until then
(`localRemindersOnly`). Runner.entitlements carries aps-environment and
the app group; Info.plist has the remote-notification background mode.

iOS extensions (added to the Xcode project with the `xcodeproj` gem, see
ios/TodayWidget and ios/ShareExtension): a WidgetKit widget and a share
extension, both in the app group `group.io.github.johancarlstedt.family`,
embedded by a copy phase that must sit BEFORE "Thin Binary" or the build
cycles. Each extension's Info.plist takes its version from
MARKETING_VERSION/CURRENT_PROJECT_VERSION, never Flutter's build name,
which only exists for Runner — empty ones fail the install. The share
extension writes the link into the group and opens `familyplanner://share`;
AppDelegate hands it to Dart on `family/share`. A real device needs a paid
Apple account for app groups; the simulator doesn't. Plugins build through
Swift Package Manager again (receive_sharing_intent is SPM-only).

Home-screen widget (Android): `TodayWidgetProvider` (RemoteViews, not
Glance) draws two strings the app writes through `home_widget` after each
sync (`updateTodayWidget`). The widget holds no keys and reads nothing:
what it shows was decrypted by the app first. iOS needs a WidgetKit
extension target and an app group; not wired.

Share-sheet import (Android): `ShareImport` wraps the shell, takes the
first http(s) link shared to the app and opens the calendar-link dialog
for a feed or the recipe import for anything else — fetched on the phone,
as every import is. iOS needs a share extension target; not wired.

"Can I…?" (spec §3 `approval_request`): the card on Today, and
RequestAnnouncer posting a notification to the parents on the change
wake. An answered one is swiped away, which sets `seen` on the request rather
than on the device, so it clears everywhere. A pending one cannot be
swiped: it is still a question. The question can be spoken instead of
typed
(`common/dictation.dart`): the phone's own dictation, on-device asked
for, nothing recorded — a seven-year-old can hold a button and talk, and
often cannot type a sentence.
Every field where someone writes words takes them spoken too
(`InputDecoration.withDictation`); not links, numbers, sizes, secrets or
recovery words. The add fields pass `onDone`, so "mjölk, ägg och bröd"
said into the list is three items at once (`spokenItems`).

Billing (docs/going-public.md, nothing gated yet): `Subscription` is one
plaintext row per family — metadata, not content, so invariant 1 stands.
It carries a random `BillingId`, which is all the billing provider ever
learns: the family id appears throughout our own API and there is no
reason a third party's records should join to ours. Devices read
`GET /v1/entitlement`; only the provider writes, on
`POST /v1/billing/events` guarded by `Billing:WebhookToken` (unset means
503, never "allow"). `SubscriptionEndpoints.Apply` is pure and tested:
it does **not** switch on event type — every event carries the expiry it
results in — and drops anything older than `LastEventAt`, because a
renewal and the billing-issue notice it resolves arrive seconds apart in
either order. The Subscriptions migration grants every family that
existed at migration time a lifetime entitlement. App side: `PaidFeature`
and `Entitlement` in domain (the list of what premium covers, and the
grace rule — a cached answer survives a week past expiry only if we
never managed to ask after it), cached in device preferences by
`entitlementProvider`, refreshed hourly from the sync cycle.

Paywall (`features/billing/premium_screen.dart`, `billing/purchases.dart`,
docs/billing.md): RevenueCat in front of both stores, configured under the
family's `BillingId` and told nothing else. Public SDK keys arrive as
`REVENUECAT_APPLE_KEY` / `REVENUECAT_GOOGLE_KEY` dart-defines; without one
`Billing.available` is false, the paywall says buying is unavailable, and
nothing else changes — the Google Maps key shape. Entitlement id `premium`,
offering `default`. After a purchase the client polls *our* server with
backoff rather than believing RevenueCat: a device that can declare itself
paid is not a paywall. The paywall shows the store's own titles and prices,
never numbers computed here, and carries the renewal terms, restore, and
the two links the stores require. The billing id is printed at the bottom
for support, which is what a promotional grant is made against.

Which server (`src/api/server_address.dart`): `API_BASE_URL` is now only
a *default*. `MembershipController.save` pins the address this install
paired against, beside the device secret, and `Unbind` clears it — so
every route into a family (created, joined, recovered, kitchen) pins
exactly once, and a shipped default can never re-home a paired phone
into looking like a wiped install. `main` reads the pin before
`runApp` and overrides `pinnedServerProvider`, which keeps
`familyApiProvider` synchronous. Welcome > Use your own server takes a
self-hoster's address, checked against `/v1/health` before it is
accepted and reduced to an origin (`baseUrl.resolve('/v1/...')` would
drop a path anyway). Pinning is not what lets the server move; DNS is.

Deployment (docs/hosting.md): the family's server runs on a rented
machine — compose with Caddy for TLS, the API, Postgres and a nightly
dump; `scripts/deploy.sh` sends backend/ and infra/ and never .env or
secrets/. The API container runs as the user owning infra/secrets,
because the image's own user cannot read a 0600 file and .NET stops the
host when a background service throws: a wrong uid crash-loops the API
rather than falling back. Migrations run on start
(`Database:ApplyMigrations`), expand-contract so last week's build keeps
working. Rate limits are per address (`Auth/RateLimiting.cs`), not per
device id, which is a header anyone can invent.

The children's cities are drawn from pictures rendered once from
Kenney's CC0 3D kits (docs/city-graphics.md): `tool/city3d/manifest.py`
says which model makes which picture, `tool/city3d/render.py` renders them
in Blender 4.5 at the city's own angle into `assets/city` (WebP, day and
`@night`, 1.6 MB), and `citySpriteName` picks one per plot from the
unchanged city data, so every city converts by itself. Anything without a
picture is drawn by hand as before. The kits and Blender live outside the
repo (`~/Tools`). zsh does not split `$VAR` into words: pass a list of
picture names as `${=VAR}`.

The icon and the store screenshots are rendered, not stored:
`tool/icon.dart` with `flutter test tool/make_icons.dart`, and
`tool/make_screenshots.dart` with `--update-goldens`, which photographs
the real screens with the invented household. The test engine ships no
fonts; both load them from the Flutter SDK.

The assistant (docs/assistant.md): a chat that reads and proposes changes
to the calendar, menu, shopping lists and one-off to-dos. The phone calls Claude with the family's own key
(secure storage, removed by `Unbind`); our server is never in the path, so
invariant 1 stands, but Anthropic sees what the conversation sends. Every
change is a card saved only on yes; repeating events are refused (scope
and invariant 6 live on the event screen). A pasted week menu is read on
the phone by `WeekMenu.read` and never sent. Parents only for now. Its tool
list is short on purpose, like the command allowlist.

School breaks (More > Lov): the municipalities' breaks are bundled data
in domain (`school_breaks.dart`, Västra Götaland's sportlov 2027 so far;
add years and counties there as data). The family's kommun is a settings
field; a break is added as an ordinary school-break absence for the
children, and a parent taking a day is a one-day absence that pauses
nothing — no new kind. On my way (family thread) guesses minutes home from
the phone's position to the home place as the crow flies (`minutesHome`),
with no routing provider, and never prompts for location.

Updates (docs/releasing.md), as in Smart Trainer: `GET /v1/app/version`
(anonymous) answers the latest and minimum build per platform from the
server's `App:*` configuration, which `scripts/play-release.sh` and
`scripts/ios-testflight.sh` set over ssh right after an upload succeeds
(`publish-server-version.sh`), never before. The app asks at the first
sync and hourly, caches the answer, shows a dismissable card on Today (a
warning below the minimum) and the same in About with "Check for a new
version"; Update opens TestFlight or Play, and a phone installed from the
Mac (`family/install`) is told to ask a parent instead.

Not built yet: recovery (Argon2id), member reminder defaults, iOS
flavours (need Xcode schemes), a photo of the whiteboard read into
homework (OCR in front of the confirm screen that already exists).

## How I'd like you to work here

- Prefer reading the relevant doc section over inferring intent from code.
- Write the test first for anything in `domain/` — that package exists to be
  provable.
- Small commits, one subsystem at a time.
- If something in the design looks wrong, say so rather than implementing around
  it. Several decisions here were reversed during design and would be reversed
  again on good evidence.

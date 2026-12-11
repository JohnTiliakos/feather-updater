# Feather Updater

A fork of [Feather](https://github.com/claration/Feather) (2.10.0) that adds
background update checks with notifications and one-tap updates, built for
large AltStore-format repos with many duplicate entries.

Unsigned IPAs are built by GitHub Actions and published as
[releases](../../releases). Sign the IPA with your certificate and install
it over your existing Feather (same bundle ID `thewonderofyou.Feather`) to
keep your library, sources, and certificates.

## What this fork adds

### Update checking
- **Background checks** roughly every 6 hours, plus a check on launch when
  the last one is stale. New updates arrive as notifications, once per app
  per version.
- **Notification tap opens that specific new version** in a sheet showing
  old version to new version, with the repo changelog when available.
- **Duplicate-safe matching.** Big repos hold many entries with the same
  bundle ID and plain name. Candidates are scored by the stored app name
  and download URL from install time, and the remote entry must be newer
  than the installed one before it counts as an update.
- **Fallback matching** for apps signed before source records existed or
  from imported IPAs: matched by bundle ID plus name, flagged only when
  the repo version is strictly newer.
- **Fast checks.** Sources fetch in parallel with a 30 second timeout, so
  one slow source no longer stalls the whole check.
- **Skip This Version** hides an update until a newer version appears.

### One-tap updates
- **Download, Sign and Install** downloads the update, signs it with your
  selected certificate and default signing options, deletes the old
  entries (the imported download and the previous app entry), and brings
  up the install prompt. No hunting through the library, no manual
  cleanup. Download Only remains available.
- **Update All** appears at the top of the Library when updates are
  waiting: download, sign, and install everything in sequence with
  install prompts queued one at a time, or download all only.
- **Library row taps** open the update prompt when an update is waiting,
  otherwise the app info sheet.
- **Certificate expiry warnings** at 30 days and 7 days before your
  signing certificate expires.

## Limits
- Silent install is not possible on iOS; the system install prompt still
  needs a tap. Everything before that tap is automated. For popup-free
  installs, switch Settings > Installation to the **idevice** method with
  a pairing file and LocalDevVPN.
- Background timing is decided by iOS based on usage. Opening Feather now
  and then keeps checks coming roughly every 6 hours.
- One-tap signing uses default signing options. Apps that need custom
  options (tweaks, name or bundle ID changes) should still be signed
  manually.

## Changelog
- **2026-12-11, one-tap update release:** Download Sign and Install with
  automatic old-entry cleanup, batch Update All, Skip This Version,
  changelog in the update sheet, certificate expiry warnings.
- **2026-12-11, build 6:** parallel source fetch with 30s timeout so
  checks finish; library row taps open the app or its update; fallback
  matching for apps without source records.
- **2026-12-11, build 2:** first release. Background update checks with
  notifications, notification tap opens that specific new version,
  duplicate-safe variant matching.

## Building locally
```
git submodule update --init --recursive
open Feather.xcworkspace
```
Keep the bundle identifier `thewonderofyou.Feather` and sign with the same
certificate to preserve your library. Run once and allow notifications.

## License
GPLv3, same as upstream Feather. All credit for the app itself goes to the
Feather project; this fork only adds the update features above.

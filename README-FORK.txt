Feather fork: background update checks, notifications, one-tap updates
Based on upstream Feather 2.10.0, commit 15ffd0f (GPLv3, same license).
Public fork: github.com/JohnTiliakos/feather-updater
Builds run on GitHub Actions; unsigned IPAs publish as releases.
Sign the IPA with your certificate and install over existing Feather
(same bundle ID thewonderofyou.Feather) to keep library, sources,
and certificates.

What this fork adds:

Update checking
1. Background checks. Every few hours iOS wakes Feather, it runs
   the update check against your sources and library, and sends
   a notification for each newly found update. One notification
   per app per version, never repeated.
2. A check also runs on launch when the last check is over
   6 hours old. The manual Library refresh button still works.
3. Duplicate-safe matching. Big repos hold many entries with the
   same bundle ID and plain name. Upstream took the first match,
   which can be the wrong variant. This fork scores candidates by
   the stored app name and download URL from install time, picks
   the best match, and requires the remote entry to be newer than
   the installed one before calling it an update.
4. Fallback matching. Apps signed before source records existed,
   or from imported IPAs, have nothing stored to match against.
   They are matched by bundle ID plus name across all sources,
   and only flagged when the repo version is strictly newer.
5. Fast checks. Sources fetch in parallel with a 30 second
   timeout, so one slow source no longer stalls the whole check.
6. Skip This Version. Dismiss an update you do not want; it
   stays hidden until a newer version appears.

One-tap updates
7. Download, Sign and Install. From the update prompt, the
   notification sheet, or the row tap, one button downloads the
   update, signs it with your selected certificate and default
   signing options, deletes the old entries (the imported
   download and the previous app entry), and brings up the
   install prompt. No hunting through the library, no manual
   cleanup. Download Only remains available.
8. Batch updates. When updates are waiting, an Updates Available
   section sits at the top of the Library with Update All:
   download, sign, and install everything in sequence (install
   prompts queue one at a time), or download all only.
9. Library row taps. Tapping a row opens its update prompt when
   an update is waiting, otherwise the app info sheet.
10. Changelog. The notification sheet shows the repo changelog
    for the new version when the source provides one.
11. Certificate expiry warning. A notification at 30 days and
    again at 7 days before your signing certificate expires.

Limits
- Silent auto install is not possible on iOS. Installing always
  needs your tap on the system prompt. This fork gets everything
  else done before that tap.
- Background timing is decided by iOS based on usage. Opening
  Feather now and then keeps checks coming roughly every 6 hours.
- One-tap signing uses your selected certificate and default
  signing options. Apps that need custom options (tweaks, name
  or bundle ID changes) should still be signed manually.

Changed files:
- Feather/Backend/Observable/UpdateNotificationManager.swift (new)
- Feather/Backend/Observable/UpdatePipelineManager.swift (new)
- Feather/Views/Library/UpdateDetailSheet.swift (new)
- Feather/Backend/Observable/UpdateManager.swift (matching, skip list)
- Feather/Backend/Observable/DownloadManager.swift (import callbacks)
- Feather/Views/Library/LibraryView.swift (Update All, install queue)
- Feather/Views/Library/LibraryCellView.swift (row tap, update actions)
- Feather/FeatherApp.swift (registration, sheet, scheduling)
- Feather/Resources/Info.plist (background task id, fetch mode)
- .github/workflows/build-ipa.yml (CI build and release)

Changelog
2026-12-11 (build 6): parallel source fetch with 30s timeout so
  checks finish; library row taps open the app or its update;
  fallback matching for apps without source records.
2026-12-11 (build 2): first release. Background update checks
  with notifications, notification tap opens that specific new
  version, duplicate-safe variant matching.
Next build: one-tap download sign install with automatic old
  entry cleanup, batch Update All, skip version, view changelog
  before installing, cleaner install sheet, certificate expiry
  warnings.

Local build on a Mac:
1. In Terminal inside the folder run:
   git submodule update --init --recursive
2. Open Feather.xcworkspace in Xcode.
3. Select the Feather target, Signing and Capabilities, pick
   your team.
4. Keep the bundle identifier thewonderofyou.Feather and sign
   with the same certificate to preserve your library.
5. Run it once and allow notifications when asked.

Batch fixes (2026-12-11): download failure handling, pipeline timeout, variants across all sources, HEAD probe handling, persisted check time, local server thread pool.

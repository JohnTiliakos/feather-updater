Feather fork: background update checks with notifications
Based on upstream Feather commit 15ffd0f (GPLv3, same license).

What this fork adds:
1. Background checks. Every few hours iOS wakes Feather, it runs
   the existing update check against your sources and library,
   and sends a notification for each newly found update. You are
   notified once per app per version, not repeatedly.
2. Tap a notification and Feather opens a sheet for that specific
   app showing old version to new version, with a Download Update
   button that uses the same download path as the Library tab.
3. Duplicate-safe matching. Big repos hold many entries with the
   same bundle ID and plain name. Upstream took the first match,
   which can be the wrong variant. This fork scores candidates by
   the stored app name and download URL from install time, picks
   the best match, and requires the remote entry to be newer than
   the installed one before calling it an update.
4. A check also runs on launch when the last check is over
   6 hours old. The manual Library check button still works.

What did not change:
- Signing, installing, sources, certificates: untouched.
- Silent auto install is not possible on iOS. Installing always
  needs your tap on the system prompt. This fork gets you to
  one tap on Download Update, then sign and install as usual.

Build steps on your Mac:
1. Unzip, then in Terminal inside the folder run:
   git submodule update --init --recursive
2. Open Feather.xcworkspace in Xcode.
3. Select the Feather target, Signing and Capabilities, pick
   your team.
4. IMPORTANT for keeping your library: install over your
   existing Feather with the same bundle identifier
   (thewonderofyou.Feather) and sign with the same certificate
   you use now. Same bundle ID plus same certificate means iOS
   treats it as an update and your library, sources, and
   certificates carry over. A different bundle ID means a fresh
   empty app.
5. Run it once and allow notifications when asked. Background
   checks are scheduled from then on. iOS decides exact timing
   based on usage, so opening Feather now and then keeps the
   checks coming roughly every 6 hours.

Changed files:
- Feather/Backend/Observable/UpdateNotificationManager.swift (new)
- Feather/Views/Library/UpdateDetailSheet.swift (new)
- Feather/Backend/Observable/UpdateManager.swift (matching fix)
- Feather/FeatherApp.swift (registration, sheet, scheduling)
- Feather/Resources/Info.plist (background task id, fetch mode)

Note: this was written without a local Xcode compile. If Xcode
reports errors, send them over and they will be fixed.

Update 2026-12-11: parallel source fetch with timeout, library row taps open app or update, fallback matching for apps without source records.

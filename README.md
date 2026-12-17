# Blink

A free, open-source break reminder for macOS. Blink lives in your menu bar, reminds you to rest your eyes, and stays out of the way while you're in a meeting or watching a video.

Native Swift + SwiftUI. No account, no analytics. Nothing leaves your Mac.

## Features

**Breaks**
- Short breaks on a timer (default 20 min work / 20 s break, the 20-20-20 rule), plus optional long breaks every N short breaks
- Presets: 20-20-20, Deep focus, Eye care, Wellness, or set your own times
- A full-screen break overlay on every display, with a countdown ring and a calming tip. Backgrounds: blurred desktop, blurred wallpaper, gradient, or animated aurora
- Skipping levels: **Casual** (skip anytime), **Balanced** (skip unlocks after a few seconds), **Hardcore** (no skipping; hides the Dock and menu bar and blocks ⌘-Tab)
- Snooze +1 / +5 / +15 min, with an optional daily snooze limit
- "Done" replaces "Skip" once a break is 80% over, and still counts as taken
- Press ⎋ twice to skip
- Your own break messages, sounds for start and end, and a volume setting
- Optionally turns the display off when a break starts

**Before a break**
- A small reminder card with a live countdown, plus *Start now* and snooze buttons

**Smart pause.** Breaks wait while:
- your camera or microphone is in use (Zoom, Meet, Teams, FaceTime…)
- a video is playing (any app, or only the frontmost one), with an ignore list
- a game, or any app you choose, is fullscreen
- a "focus app" you choose is frontmost, fullscreen, or just open
- you're typing or dragging (a due break waits up to 30 s)
- After a pause, there's a grace period before a due break appears
- Time away from the Mac counts as a break and resets the timer. Locking the screen and sleep are detected too

**Wellness nudges**
- Blink, posture and water reminders, plus your own (up to 8), shown as a small pill that fades away

**Schedule and automation**
- Office hours: run only on chosen days and times
- Run a shell command (or `shortcuts run …`) when a break starts or ends
- URL scheme for Shortcuts, Raycast, Alfred or scripts: `open blink://break`

**Stats**
- Screen time, breaks taken / skipped / snoozed, longest and median session, top apps, and a 7-day chart
- A 0–100 Screen Score: 60 points for keeping sessions short, 40 points for taking your breaks

**Other**
- Launch at login, countdown in the menu bar, and global shortcuts
- Break screens and reminders are hidden from screen recordings and screen shares

## Install

Needs macOS 13 or later.

### Option A: download a release

1. Download `Blink-x.y.z.zip` from [Releases](https://github.com/hussainshaikh12/Blink/releases) and unzip it.
2. Drag `Blink.app` into **Applications**.
3. Open it. If macOS blocks it, see below.

#### "Blink can't be opened" / "Apple could not verify…"

macOS Gatekeeper warns about any app downloaded from the internet that isn't signed with a paid Apple Developer ID and notarized by Apple. Builds without that are safe to open, but you have to allow them once:

**macOS 15 Sequoia and later**
1. Open Blink. When the warning appears, click **Done** (not *Move to Trash*).
2. Open **System Settings → Privacy & Security**.
3. Scroll down to *"Blink" was blocked to protect your Mac* and click **Open Anyway**.
4. Confirm with your password or Touch ID. Then click **Open Anyway** again.

**macOS 13–14**: right-click (or Control-click) `Blink.app` → **Open** → **Open**.

**Terminal (any version)**: remove the quarantine flag macOS adds to downloads:

```bash
xattr -dr com.apple.quarantine /Applications/Blink.app
```

You only need to do this once per downloaded version.

### Option B: build it yourself (no warning)

Apps you build on your own Mac aren't quarantined, so there is no warning. Needs the Swift toolchain (Xcode, or just the Command Line Tools: `xcode-select --install`).

```bash
git clone https://github.com/hussainshaikh12/Blink.git
cd Blink
scripts/build-app.sh
cp -R build/Blink.app /Applications/
open /Applications/Blink.app
```

## Signing & notarizing (for maintainers)

To ship a release that opens with **no warning at all**, the app must be signed with a *Developer ID* certificate and notarized by Apple. A free Apple ID can't do this; it needs the [Apple Developer Program](https://developer.apple.com/programs/) (US$99/year).

**One-time setup**

1. Join the Apple Developer Program.
2. Create a **Developer ID Application** certificate. The easiest way is Xcode → Settings → Accounts → *Manage Certificates* → **+** → *Developer ID Application*. Without Xcode: make a CSR in Keychain Access (*Certificate Assistant → Request a Certificate from a Certificate Authority*), upload it at [developer.apple.com/account/resources/certificates](https://developer.apple.com/account/resources/certificates), and double-click the downloaded `.cer`.
3. Check that it's installed and copy its full name:
   ```bash
   security find-identity -v -p codesigning
   # 1) ABC123… "Developer ID Application: Your Name (TEAMID)"
   ```
4. Create an [app-specific password](https://account.apple.com) (Sign-In and Security → App-Specific Passwords), then save notarization credentials in your keychain:
   ```bash
   xcrun notarytool store-credentials blink-notary \
     --apple-id "you@example.com" --team-id "TEAMID" --password "abcd-efgh-ijkl-mnop"
   ```

**Each release**

```bash
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE=blink-notary \
scripts/release.sh
```

`scripts/release.sh` builds the app, signs it with the hardened runtime, submits it to Apple, waits for notarization, staples the ticket to the app, checks it with `spctl`, and writes `build/Blink-<version>.zip`. Upload that zip to a GitHub Release. Bump `CFBundleShortVersionString` in `Resources/Info.plist` first.

Run `scripts/release.sh` without the variables to get an ad-hoc signed zip. It works, but users will see the warning above.

If notarization fails, see Apple's log:

```bash
xcrun notarytool log <submission-id> --keychain-profile blink-notary
```

## Keyboard shortcuts

| Action | Shortcut |
| --- | --- |
| Take a break now | ⌃⌥⌘B |
| Take a long break | ⌃⌥⌘L |
| Pause / resume | ⌃⌥⌘P |
| Skip the current break | ⎋ ⎋ |

Right-click the menu bar icon for a quick menu.

## URL scheme

```bash
open "blink://break"               # short break now
open "blink://break?seconds=120"   # custom-length break
open "blink://long-break"
open "blink://skip"
open "blink://snooze?minutes=5"
open "blink://pause?minutes=30"    # omit minutes to pause until resumed
open "blink://resume"
open "blink://reset"
open "blink://settings"
```

## How detection works (no permissions needed)

| Signal | How |
| --- | --- |
| Camera / mic in use | CoreMediaIO / CoreAudio `DeviceIsRunningSomewhere`. Only reads device state, never opens the device |
| Video playing | Apps that hold a "keep display awake" power assertion (`IOPMCopyAssertionsByProcess`) |
| Fullscreen | Window bounds from `CGWindowListCopyWindowInfo`. Games are detected by their app category |
| Idle / typing | `CGEventSource.secondsSinceLastEventType` |

## Development

```
Sources/BlinkCore/   pure scheduling logic (BreakEngine, ScreenScore): unit tested
Sources/Blink/       the AppKit/SwiftUI app: menu bar, overlay, settings, detectors
Tests/                 Swift Testing tests
scripts/               build-app.sh, release.sh, test.sh, make-icon.swift
```

```bash
scripts/test.sh                 # unit tests (works with only the Command Line Tools)
swift run Blink               # run without bundling (launch at login & URL scheme need the .app)
swift scripts/make-icon.swift   # regenerate the app icon
```

`BreakEngine` is a pure state machine: feed it ticks (elapsed time, idle seconds, paused, typing) and it returns events (`reminder`, `breakStarted`, `breakFinished`, `breakSkipped`, `snoozed`, `idleReset`). Put new scheduling behavior there, with a test.

### Ideas / roadmap
- Calendar-aware pausing (EventKit)
- Screen-recording detection
- Shortcut recorder for custom hotkeys
- Per-site browser stats
- Localization
- Signed and notarized releases, plus a Homebrew cask

PRs welcome.

## License

MIT

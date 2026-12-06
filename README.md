# kxisland (Boring Notch kx version)

**English** | [中文](README.zh-CN.md)

> **Test build, not a stable release.** The code went through a review and the bugs it found are fixed ([details](#code-review)), but it has still only been checked on my own Mac and not on any other computer. It is a test build with some checking behind it, nothing more. Read the [disclaimer](#disclaimer) before installing.

kxisland is one macOS notch app made by combining [Boring Notch](https://github.com/TheBoredTeam/boring.notch) and [Open Island](https://github.com/Octane0411/open-vibe-island). The merge and the new features were written with Claude (through Claude Code).

It keeps what Boring Notch does (music, calendar, shelf, HUD) and adds:

- Claude Code permission, question and finished cards in the notch: allow, deny or answer without switching windows.
- A Claude indicator in the closed notch while Claude is working or waiting for you.
- A Claude usage bar in the closed notch: next to music, next to the Claude indicator, or on its own when the notch is idle.
- A Usage tab in the open notch: what is left of the 5-hour and weekly quotas, and an estimated API cost of your Claude Code logs.
- A Weather tab in the open notch: current conditions, the next 8 hours and 5 days, from Open-Meteo. Pick a city in Settings > Weather, or turn on "Use current location".
- Automatic Claude login renewal: when Claude Code's sign-in expires, kxisland starts Claude Code in the background for a few seconds so it renews its own login, then reads the usage again.
- Updates from this repository's Releases (Sparkle), signed and checked before installing.
- A Chinese / English interface: Settings > General > Language. English is the default.

## 📋 Roadmap

- [x] Boring Notch features: music, calendar, shelf, HUD 🎧
- [x] Claude Code permission, question and finished cards in the notch 🤖
- [x] Claude indicator in the closed notch ✨
- [x] Claude usage bar, also shown when no music is playing 📊
- [x] Chinese / English interface 🌐
- [x] Time left until the Claude usage resets ⏱️
- [x] Battery level of paired devices 🔋
- [ ] Quick app launcher 🚀
- [ ] Bluetooth live activity: an AirPods-style animation when a device connects 🎧
- [x] Weather view ⛅
- [x] A new tab in the open notch with detailed Claude usage 📈
- [ ] Support for other AI coding tools 🧩

## What's new in 2.7.3-kx.5

New:

- **Weather tab**: the fifth tab in the open notch. Current temperature, feels-like, high / low, wind and humidity; the next 8 hours; the next 5 days. Data comes from Open-Meteo (no account or key). The location is a city you pick in Settings > Weather; "Use current location" is off by default and asks for location access only when you turn it on. The tab fits the open notch on every screen size, so the tab icons no longer jump when you switch to it.
- **Claude login renewal**: when Claude Code's access token expires, the usage bar and Usage tab no longer stay on "Login expired". kxisland runs Claude Code hidden for a few seconds so it renews its own login, waits for the Keychain item to change, then reads the usage again. kxisland never reads the refresh token. It can be turned off in Settings > Claude Code ("Renew the Claude login automatically").
- **Remote update**: the app updates itself from GitHub Releases (see [Install](#install), step 5).

Fixed:

- Turning off the shelf hid the whole tab bar, so the Claude, Usage and Weather tabs could not be reached. The tab bar now always shows; with the shelf off only the Shelf button is removed. Related: the notch no longer reopens on, or switches to, the Shelf tab when the shelf is off.
- A second review (2026-12-06) of the login renewal found and fixed:
  - Renewal pressed Return every 0.8 seconds whatever Claude Code showed, so it could pick the default item of a login or first-run menu (and open a browser login). It now reads the screen: a login or setup screen stops the attempt with "Claude Code needs you to log in again", the folder-trust prompt gets one Return, and `/status` is sent only once the input box shows. The screen is read in memory only and never logged.
  - Turning off "Read usage from your Claude account" during a renewal was undone when the renewal finished.
  - With automatic renewal off, "Refresh now" still started Claude Code.
  - The failure reason showed the raw process status ("status 256") instead of the exit code or signal.

  Four other suspected issues from that review could not be reproduced and were left unchanged.

How this was checked: Debug and Release builds compile; the Release build is installed and running on my own Mac; renewal was tested with fake `claude` scripts and one run of the real Claude Code. **Not checked yet**: renewal of a token that has really expired, the location permission prompt for the Weather tab, and anything on another computer.

## Code review

In v2.7.3-kx.4 the whole project was reviewed with Claude Code. Only bugs that could be confirmed from the code (and, where possible, with a small test program) were counted. Five were found and fixed:

- The Usage tab's "This week's window" cost was too high when the 7-day reset time in the quota data had already passed (for example old status line data): it counted from the old window up to now. It now shows no data instead.
- Turning off "Show Claude usage in the closed notch" also stopped the Usage tab from reading the quota. The tab now reads it while it is shown.
- In the Chinese interface, a "$1" inside Claude's own text in a session summary (for example `awk '{print $1}'`) was replaced with the tool name.
- Reconnecting to the Claude hooks bridge retried every 2 seconds instead of backing off up to 30 seconds.
- Token counts near a unit boundary showed as "1000K" instead of "1M".

How the fixes were checked: the Debug build compiles; the changed functions were tested with small programs; the Usage tab fix was tried in the running Debug app; the Release build was installed and started on my own Mac. The fixes have **not** been tried on any other computer, and the review does not mean the app is free of bugs.

## Download

Get the `.dmg` from [Releases](https://github.com/LB21321610/kxisland/releases).

## Install

1. Open the `.dmg` and drag **Boring Notch.app** into **Applications**.
   It has the same file name and bundle ID as the original Boring Notch, so it replaces an existing Boring Notch and uses the same settings. Do not run both.
2. The app is not notarized by Apple, so macOS blocks it the first time. Go to System Settings > Privacy & Security and click **Open Anyway**, or run:

   ```bash
   xattr -dr com.apple.quarantine "/Applications/Boring Notch.app"
   ```

3. For the Claude features: Settings > Claude Code > **Install hooks**. This changes `~/.claude/settings.json`; a backup copy is saved next to it first.
4. For the usage bar: Settings > Claude Code > Usage bar > **Refresh now**, then choose **Always Allow** in the Keychain prompt. Do this again after every update.
5. Updates: from 2.7.3-kx.5 on, the app updates itself from this repository's Releases. It checks once a day and asks before installing; you can also click **Check for Updates…** in the menu bar icon or in Settings > About. Versions before kx.5 cannot do this: install kx.5 by hand once. After an update, do step 4 again.

## Requirements

- Apple silicon Mac (the build is arm64 only).
- macOS 14 or later is the build target, but only macOS 26.6 has been tried.
- Claude Code, signed in, for the Claude features.

## Disclaimer

- This is a **test build**, not a final or stable release. Things may break or change at any time. A code review was done and its fixes were checked on my own Mac only; that is some checking, not a guarantee.
- It has **only been checked on my own computer** (an Apple silicon MacBook with a notch, macOS 26.6). It has not been tried on any other Mac, macOS version, display setup or Claude Code version. **It is not promised to work anywhere else.**
- The software is provided **as is, without any warranty**, as stated in sections 15 and 16 of the GPL-3.0. You use it at your own risk. I am not responsible for crashes, data loss, changed settings or any other problem it causes.
- Installing the hooks edits your Claude Code settings file (a backup is made first). Approving or denying a request in the notch has the same effect as doing it in Claude Code.
- Login renewal starts Claude Code in the background for a few seconds (with hooks turned off) when its sign-in has expired. Turn it off in Settings > Claude Code if you do not want that.
- The Weather tab sends the chosen city's (or your current location's) coordinates to Open-Meteo. Open-Meteo's free service is for non-commercial use.
- The usage bar reads Claude Code's own sign-in from your Keychain and asks Anthropic for your usage through an undocumented endpoint, which may stop working at any time.
- This project is not made, endorsed or supported by the Boring Notch team, the Open Island authors or Anthropic. Please do not report problems with this build to them.

## Thanks

- **[Boring Notch](https://github.com/TheBoredTeam/boring.notch)** by TheBoredTeam: the notch app this is built on.
- **[Open Island](https://github.com/Octane0411/open-vibe-island)** by Octane0411 and contributors: the Claude Code hooks, session tracking and cards.
- **Claude** by Anthropic: wrote the merge and the new features together with me in Claude Code.

## Licence

GPL-3.0, the same as both original projects (see [`upstream/boring.notch/LICENSE`](upstream/boring.notch/LICENSE) and [`upstream/open-vibe-island/LICENSE`](upstream/open-vibe-island/LICENSE)). The full source is this repository.

## For developers

### Layout

- `upstream/open-vibe-island/`: Open Island (Swift package, macOS 14+, Swift 6.2). Agent hooks, bridge socket, session state, approval, question and finished cards.
- `upstream/boring.notch/`: Boring Notch (Xcode project, macOS 14+). Notch window, music, calendar, shelf, HUD, plus the kxisland code in `boringNotch/ClaudeIsland/`.
- `tools/dev/`: test, package and install scripts.
- `docs/`: plans and the handoff notes (in Chinese).

Both upstreams are squashed `git subtree` imports. Remotes: `upstream-island`, `upstream-notch`.

### Build

```bash
cd upstream/open-vibe-island && swift build
```

```bash
cd upstream/boring.notch && xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration Debug -destination 'platform=macOS' CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM="" build
```

Package and install the Release build:

```bash
bash tools/dev/install.sh
```

Publish an update (commit and push first; needs the Sparkle signing key in the login keychain):

```bash
bash tools/dev/release.sh docs/release-notes/kx.<N>.md
```

### Pull upstream updates

```bash
git subtree pull --prefix=upstream/open-vibe-island upstream-island main --squash
```

```bash
git subtree pull --prefix=upstream/boring.notch upstream-notch main --squash
```

# kxisland (Boring Notch kx version)

**English** | [中文](README.zh-CN.md)

> **2.7.3-kx.10 is the first official release.** The code went through several reviews and the bugs they found are fixed ([details](#code-review)). It has still only been checked on my own Mac and not on any other computer. Read the [disclaimer](#disclaimer) before installing.

kxisland is one macOS notch app made by combining [Boring Notch](https://github.com/TheBoredTeam/boring.notch) and [Open Island](https://github.com/Octane0411/open-vibe-island). The merge and the new features were written with Claude (through Claude Code).

It keeps everything Boring Notch does (music, calendar, shelf, HUD) and adds Claude Code cards and usage, weather and device battery to the notch. The full list is under [Features](#features).

## Features

Latest version: **2.7.3-kx.10** (first official release). Everything below is in that version.

### Claude Code in the notch

- **Permission cards**: when Claude Code asks to run a tool, the notch opens with the request. Click **Allow** or **Deny**, or **Later** to put it off. Requests the notch can't answer say "Approve this one in the terminal".
- **Question cards**: when Claude asks you a question, pick an option (several if it allows) or type your own answer, then **Submit**.
- **Finished cards**: a short card with a summary when Claude finishes a task. Can be turned off.
- The notch opens by itself for permission requests and questions, and goes back to the tab you were on afterwards. Can be turned off.
- **Claude indicator** in the closed notch while Claude is working or waiting for you, next to the music if music is playing.
- A **Claude tab** in the open notch lists the tracked sessions (running and waiting).
- Sessions that were already running are picked up again when the app starts.
- **Install / remove hooks** from Settings > Claude Code. A backup of `~/.claude/settings.json` is saved before every change.

### Claude usage

- **Usage bar** in the closed notch: how much of the 5-hour and weekly quotas is left, and the time until each resets. It sits next to the music or the Claude indicator, and can also show on its own when the notch is idle.
- **Usage tab** in the open notch: both quotas with their reset times, extra usage (when your plan has it), and an estimated API cost of your Claude Code logs for today, this week's window and this month, from a built-in price table. Models without a price are left out and marked. The tab says where the numbers came from (for example "Claude Code · 3 min ago").
- **Three ways to read usage**, the newest wins:
  - your Claude account, using Claude Code's login in the Keychain (at most once a minute);
  - Claude Code's status line while Claude is running;
  - Claude Code's own `/usage` panel, when the Keychain can't be used. kxisland starts Claude Code hidden for a few seconds, at most every 15 minutes and not while Claude is running. Nothing is sent to the model. This also renews an expired Claude login.
- Usage is read again right after a quota window resets.
- **Refresh now** in Settings > Claude Code > Usage bar.

### Weather

- **Weather tab** in the open notch: temperature, feels-like, high / low, wind and humidity now; the next 8 hours; the next 5 days.
- Data from Open-Meteo, with no account or key.
- Pick a city in Settings > Weather (search works in English and Chinese), or turn on **Use current location** (off by default; location is looked up about 1 km accurate and never tracked).

### Device battery

- Battery of your **iPhone** and **Bluetooth devices** such as AirPods (left, right and case).
- Add devices in Settings > Devices. **Add iPhone…** searches for a nearby iPhone only while that window is open (up to 30 s). **Add Device…** picks from devices already paired with this Mac. Other devices are never read or connected to.
- The open notch shows the battery next to the header, iPhone first. Click it for the **Devices page** with every device and a refresh button.
- When a device connects or drops below the low-battery level (20% by default), a short line slides in under the camera. The Claude usage bar stays where it is.
- The iPhone is read every 10 minutes; connected Bluetooth devices every 5 minutes, and a few times right after they connect.

### Interface and updates

- **Chinese / English interface**: Settings > General > Language. English is the default.
- **Updates from this repository's Releases** (Sparkle): checks once a day and asks before installing; **Check for Updates…** is in the menu bar icon and in Settings > About. Every update is signed and checked.
- The tab bar stays even when the shelf is turned off, and every tab fits the open notch on each screen size.

### From Boring Notch

Everything Boring Notch does is kept:

- **Music**: album art, controls, a visualizer and a live activity in the closed notch, for Apple Music, Spotify, YouTube Music and other apps that report what is playing.
- **Calendar and reminders** in the open notch.
- **Shelf**: drop files onto the notch to keep them for later or share them (AirDrop and other services).
- **System HUD replacement** for volume, brightness and keyboard backlight (needs Accessibility access).
- **Battery** of the Mac and charging alerts.
- **Mirror**: a camera preview in the notch.
- Gestures, hover and size settings, multiple displays, launch at login, and hiding the notch in full screen.

## 📋 Roadmap

- [x] Boring Notch features: music, calendar, shelf, HUD 🎧
- [x] Claude Code permission, question and finished cards in the notch 🤖
- [x] Claude indicator in the closed notch ✨
- [x] Claude usage bar, also shown when no music is playing 📊
- [x] Chinese / English interface 🌐
- [x] Time left until the Claude usage resets ⏱️
- [x] Battery level of paired devices 🔋
- [ ] Quick app launcher 🚀
- [x] Bluetooth live activity: an AirPods-style animation when a device connects 🎧
- [x] Weather view ⛅
- [x] A new tab in the open notch with detailed Claude usage 📈
- [ ] Support for other AI coding tools 🧩

## Version history

- **kx.10** (first official release): when the account endpoint is rate limited (429), usage is read through Claude Code and the endpoint is left alone until the back-off ends; six fixes from a review of that fallback; a security review of those fixes found no vulnerabilities.
- **kx.9**: new About page: release name shows the kx version, "New features I made" lists what this version adds, and the Boring Notch team line at the bottom is removed.
- **kx.8**: usage is read through Claude Code's `/usage` panel when the Keychain can't be used (Claude Code rewrites its Keychain item each time it renews the login, which takes away "Always Allow"). This replaces the kx.5 login renewal switch. Checked on my Mac through a real login expiry.
- **kx.7**: refresh button on the Devices page.
- **kx.6**: battery of the iPhone and Bluetooth devices; usage is read right after a quota window resets.
- **kx.5**: Weather tab, automatic Claude login renewal, self-update from GitHub Releases, the tab bar no longer disappears when the shelf is off, and four fixes from a second review of the login renewal.
- **kx.4**: five fixes from a review of the whole project (see [Code review](#code-review)).
- **kx.3**: Usage tab with quotas and estimated cost.
- **kx.2**: usage bar also shown when the notch is idle or Claude is running.
- **kx.1**: Boring Notch and Open Island merged into one app.

Release notes from kx.5 on are on the [Releases](https://github.com/LB21321610/kxisland/releases) page.

**Not checked yet**: the location permission prompt for the Weather tab, the device connect line with real AirPods after the last timing change, an iPhone read after hours locked, a real 429 from the account endpoint (only simulated so far), and anything on another computer.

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
4. For the usage bar: Settings > Claude Code > Usage bar > **Refresh now**, then choose **Always Allow** in the Keychain prompt. If you skip this, or the access is lost later, usage is read through Claude Code instead (see [Claude usage](#claude-usage)).
5. For device battery: Settings > Devices > **Add iPhone…** or **Add Device…**, and allow Bluetooth when macOS asks. macOS may ask again after an update.
6. Updates: from 2.7.3-kx.5 on, the app updates itself from this repository's Releases. It checks once a day and asks before installing; you can also click **Check for Updates…** in the menu bar icon or in Settings > About. Versions before kx.5 cannot do this: install the latest version by hand once.

## Requirements

- Apple silicon Mac (the build is arm64 only).
- macOS 14 or later is the build target, but only macOS 26.6 has been tried.
- Claude Code, signed in, for the Claude features.
- Bluetooth, for device battery.

## Disclaimer

- kx.10 is the first official release, but it is not guaranteed to be bug-free and things may still change. Code reviews were done and their fixes were checked on my own Mac only; that is some checking, not a guarantee.
- It has **only been checked on my own computer** (an Apple silicon MacBook with a notch, macOS 26.6). It has not been tried on any other Mac, macOS version, display setup or Claude Code version. **It is not promised to work anywhere else.**
- The software is provided **as is, without any warranty**, as stated in sections 15 and 16 of the GPL-3.0. You use it at your own risk. I am not responsible for crashes, data loss, changed settings or any other problem it causes.
- Installing the hooks edits your Claude Code settings file (a backup is made first). Approving or denying a request in the notch has the same effect as doing it in Claude Code.
- When the Keychain can't be used, kxisland starts Claude Code in the background for a few seconds (with hooks turned off) to read its `/usage` panel, which also renews an expired sign-in. Turn it off in Settings > Claude Code ("Read usage through Claude Code when the Keychain can't be used") if you do not want that.
- Device battery reads only the devices you add. The iPhone is reached over Bluetooth Low Energy for about a second at a time.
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
- `upstream/boring.notch/`: Boring Notch (Xcode project, macOS 14+). Notch window, music, calendar, shelf, HUD, plus the kxisland code (Claude, usage, weather, devices) in `boringNotch/ClaudeIsland/`.
- `tools/dev/`: test, package and install scripts.
- `docs/`: plans, handoff notes and release-note drafts (in Chinese). Kept locally, not in this repository.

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

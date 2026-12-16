# kxisland (Boring Notch kx version)

**English** | [中文](README.zh-CN.md)

> **The latest version is 2.7.3-kx.16.** 2.7.3-kx.10 was the first official release. The code went through several reviews and the bugs they found are fixed ([details](#code-review)). It has still only been checked on my own Mac and not on any other computer. Read the [disclaimer](#disclaimer) before installing.

kxisland is one macOS notch app made by combining [Boring Notch](https://github.com/TheBoredTeam/boring.notch) and [Open Island](https://github.com/Octane0411/open-vibe-island). The merge and the new features were written with Claude (through Claude Code).

It keeps everything Boring Notch does (music, calendar, shelf, HUD) and adds Claude Code and Codex cards, conversations, usage and usage alerts, audio bars that follow the music, weather and device battery to the notch. The full list is under [Features](#features).

## Features

Latest version: **2.7.3-kx.16**. Everything below is in that version.

### Claude Code and Codex in the notch

- **Permission cards**: when Claude Code asks to run a tool, the notch opens with the request. Click **Allow** or **Deny**, or **Later** to put it off. Requests the notch can't answer say "Approve this one in the terminal".
- **Question cards**: when Claude asks you a question, pick an option (several if it allows) or type your own answer, then **Submit**.
- **Finished cards**: a short card with a summary when Claude finishes a task. Can be turned off.
- The notch opens by itself for permission requests and questions, and goes back to the tab you were on afterwards. Can be turned off.
- **Claude indicator** in the closed notch while Claude is working or waiting for you, next to the music if music is playing.
- A **Claude tab** in the open notch lists the tracked sessions (running and waiting).
- **Conversations in the notch**: click a session in the Claude tab to see its last six messages. They update as Claude replies, and the notch grows a little taller while a conversation is open.
- **Codex sessions** (the command line and the desktop app) show in the same tab, each session tagged "Claude" or "Codex", with permission and finished cards. On a Codex permission card, **Answer in Codex** hands the request back so Codex asks in its own window.
- Sessions that were already running are picked up again when the app starts.
- **Install / remove hooks** from Settings > AI (the pane was called "Claude Code" before kx.13). A backup of `~/.claude/settings.json` is saved before every change.
- **Codex hooks** are installed from Settings > AI > Codex. kxisland adds its own entries to `~/.codex/hooks.json`, backs up every file it changes, and marks its own hooks as trusted in Codex so they run without asking. Other hooks are never touched.
- **Experimental, off by default, not recommended**: send a message from the notch into a Claude desktop app session (Settings > AI > Experimental). It drives the desktop app's window through Accessibility, behind your other windows, so an update to the desktop app or macOS can break it. If a send fails, the text is copied to the clipboard and is never sent to another session.

### Usage (Claude and Codex)

- **Usage bar** in the closed notch: how much of the 5-hour and weekly quotas is left, and the time until each resets. It sits next to the music or the Claude indicator, and can also show on its own when the notch is idle.
- **Usage tab** in the open notch: both quotas with their reset times, extra usage (when your plan has it), and an estimated API cost of your Claude Code logs for today, this week's window and this month, from a built-in price table. Models without a price are left out and marked. The tab says where the numbers came from (for example "Claude Code · 3 min ago").
- **Three ways to read usage**, the newest wins:
  - your Claude account, using Claude Code's login in the Keychain (at most once a minute). The login is read through macOS's own `security` tool, which the Keychain item already trusts, so Claude Code's login renewals (about every 8 hours) should no longer bring back the Keychain password prompt. If that read fails, the previous way of reading is used;
  - Claude Code's status line while Claude is running;
  - Claude Code's own `/usage` panel, when the Keychain can't be used. kxisland starts Claude Code hidden for a few seconds, at most every 15 minutes and not while Claude is running. Nothing is sent to the model. This also renews an expired Claude login.
- Usage is read again right after a quota window resets.
- **Run-out forecast**: under each 5-hour bar in the Usage tab (Claude and Codex), a line says when it runs out at the current pace, or that it lasts until the reset.
- **Reset line**: when a 5-hour window you have used resets, a short line under the camera says so.
- **Refresh now** in Settings > AI > Usage bar.
- **Codex usage**: the closed notch and the Usage tab can each show Claude, Codex or both (Settings > AI > Usage bar). Codex numbers come from Codex's session logs, or from your Codex account (on by default, at most every 5 minutes, and only while Codex usage is shown).

### Usage alerts

- Every window of Claude and Codex usage is watched. At **80% used** an orange alert fires and the window's label turns orange; at **95% used** a second, red alert fires (neither makes a sound). When a window is **used up**, a sound plays once.
- Every alert slides out a short line under the camera; if that window's gauge is in the closed notch, it flashes too.
- Each alert fires once per window, and waits while the notch is open.
- Each alert, and the reset line, can be turned off in Settings > AI > Usage alerts.

### Audio bars that follow the music

- The four bars in the closed notch move with the sound of the app that is playing music (macOS 14.2 or later). The sound is only measured, never recorded or saved.
- macOS asks for audio recording permission the first time. Without it, or on older macOS, the bars stay random as before. Settings > Appearance shows which mode is on and why.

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

- **Music**: album art, controls, a visualizer and a live activity in the closed notch, for Apple Music, Spotify, YouTube Music and other apps that report what is playing. kxisland adds a tilt of the album art toward the pointer, with a highlight (Settings > Appearance > Media).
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
- [x] Codex sessions, cards and usage in the notch 🧩
- [x] Usage alerts when a quota runs low or out 🔔
- [x] Audio bars that follow the music 🎵
- [x] Claude conversations in the notch 💬
- [ ] Support for more AI coding tools 🧩

## Version history

- **kx.16**: a speed pass. On my Mac the closed notch went from about 10-13% CPU to about 0.5% (its endless animations now run in Core Animation instead of redrawing the window every frame), and each hook event from about 143 ms to about 4 ms (no helper processes for the terminal lookup). The faster hooks are used after **Settings > AI > Reinstall hooks** (for Claude and for Codex); until then the old hooks keep working. Also three fixes from a code review of that pass (no constant redraw of the critical usage gauge with Reduce Motion on, its glow set the way AppKit expects, and the music bars' level reference relaxing at the right speed after a pause).
- **kx.15**: 5-hour run-out forecast in the Usage tab, a second usage alert at 95%, a reset line when a 5-hour window resets, and every build signed with the same certificate so macOS keeps permissions across updates; fixes from two rounds of checks.
- **kx.14**: the album art in the open notch tilts toward the pointer, with a highlight.
- **kx.13**: Codex sessions in the Claude tab with permission and finished cards; Codex usage in the closed notch and the Usage tab; usage alerts for Claude and Codex; the "Claude Code" settings pane renamed to "AI"; kxisland's own Codex hooks are trusted automatically; four fixes from a code review (no Codex process in the background unless Codex usage is shown, no retry every minute after a failed Codex account read, no crash when Codex exits early, Codex prompts starting with "<" show in the conversation view).
- **kx.12**: audio bars in the closed notch follow the music; Claude conversations in the Claude tab; experimental sending to Claude desktop app sessions (off by default); typing now works in the free-form answer of a question card; scrolling fast in the session list no longer closes the notch.
- **kx.11**: Claude Code's login is read through macOS's `security` tool first, so the Keychain password prompt should no longer come back after each login renewal.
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

**Not checked yet**: the location permission prompt for the Weather tab, the device connect line with real AirPods after the last timing change, an iPhone read after hours locked, a real 429 from the account endpoint (only simulated so far), the `security` Keychain read across a real Claude Code login renewal, experimental sending with the desktop app in English (only tested with Claude desktop app 18.57950.1 in Chinese), Codex on a paid plan (only a free plan so far), and anything on another computer.

## Code review

In v2.7.3-kx.4 the whole project was reviewed with Claude Code. Only bugs that could be confirmed from the code (and, where possible, with a small test program) were counted. Five were found and fixed:

- The Usage tab's "This week's window" cost was too high when the 7-day reset time in the quota data had already passed (for example old status line data): it counted from the old window up to now. It now shows no data instead.
- Turning off "Show Claude usage in the closed notch" also stopped the Usage tab from reading the quota. The tab now reads it while it is shown.
- In the Chinese interface, a "$1" inside Claude's own text in a session summary (for example `awk '{print $1}'`) was replaced with the tool name.
- Reconnecting to the Claude hooks bridge retried every 2 seconds instead of backing off up to 30 seconds.
- Token counts near a unit boundary showed as "1000K" instead of "1M".

Later releases were reviewed again (kx.5, kx.10, kx.13, kx.15 and kx.16); their fixes are listed under [Version history](#version-history).

How the kx.4 fixes were checked: the Debug build compiles; the changed functions were tested with small programs; the Usage tab fix was tried in the running Debug app; the Release build was installed and started on my own Mac. The fixes have **not** been tried on any other computer, and the review does not mean the app is free of bugs.

## Download

Get the `.dmg` from [Releases](https://github.com/LB21321610/kxisland/releases).

## Install

1. Open the `.dmg` and drag **Boring Notch.app** into **Applications**.
   It has the same file name and bundle ID as the original Boring Notch, so it replaces an existing Boring Notch and uses the same settings. Do not run both.
2. The app is not notarized by Apple, so macOS blocks it the first time. Go to System Settings > Privacy & Security and click **Open Anyway**, or run:

   ```bash
   xattr -dr com.apple.quarantine "/Applications/Boring Notch.app"
   ```

3. For the Claude features: Settings > AI > **Install hooks**. This changes `~/.claude/settings.json`; a backup copy is saved next to it first.
4. For the usage bar: Settings > AI > Usage bar > **Refresh now**, then choose **Always Allow** in the Keychain prompt if one appears. If you skip this, or the access is lost later, usage is read through Claude Code instead (see [Usage](#usage-claude-and-codex)).
5. For Codex: Settings > AI > Codex > **Install hooks**. New Codex sessions use them.
6. For audio bars that follow the music: allow audio recording when macOS asks. For experimental sending to the Claude desktop app: allow Accessibility. From 2.7.3-kx.15 on, every version is signed with the same certificate, so macOS keeps these permissions across updates. The first update to kx.15 or later asks once more.
7. For device battery: Settings > Devices > **Add iPhone…** or **Add Device…**, and allow Bluetooth when macOS asks. As with the permissions above, it is asked once more when you first update to kx.15 or later, and not after that.
8. Updates: from 2.7.3-kx.5 on, the app updates itself from this repository's Releases. It checks once a day and asks before installing; you can also click **Check for Updates…** in the menu bar icon or in Settings > About. Versions before kx.5 cannot do this: install the latest version by hand once.

## Requirements

- Apple silicon Mac (the build is arm64 only).
- macOS 14 or later is the build target, but only macOS 26.6 has been tried.
- macOS 14.2 or later for audio bars that follow the music.
- Claude Code, signed in, for the Claude features.
- Codex (command line or desktop app), for the Codex features.
- Bluetooth, for device battery.

## Disclaimer

- kx.10 is the first official release, but it is not guaranteed to be bug-free and things may still change. Code reviews were done and their fixes were checked on my own Mac only; that is some checking, not a guarantee.
- It has **only been checked on my own computer** (an Apple silicon MacBook with a notch, macOS 26.6). It has not been tried on any other Mac, macOS version, display setup or Claude Code version. **It is not promised to work anywhere else.**
- The software is provided **as is, without any warranty**, as stated in sections 15 and 16 of the GPL-3.0. You use it at your own risk. I am not responsible for crashes, data loss, changed settings or any other problem it causes.
- Installing the hooks edits your Claude Code settings file (a backup is made first). Approving or denying a request in the notch has the same effect as doing it in Claude Code.
- When the Keychain can't be used, kxisland starts Claude Code in the background for a few seconds (with hooks turned off) to read its `/usage` panel, which also renews an expired sign-in. Turn it off in Settings > AI ("Read usage through Claude Code when the Keychain can't be used") if you do not want that.
- Installing the Codex hooks edits `~/.codex/hooks.json` (and turns on hooks in `~/.codex/config.toml` if they are off) after saving backups, then marks kxisland's own hooks as trusted in Codex. Reading Codex usage from your account starts Codex in the background for about a second (no session, nothing sent to the model). Turn it off in Settings > AI > Codex if you do not want that.
- The audio bars only measure how loud the music app is; the sound is never recorded or saved.
- Experimental sending to the Claude desktop app drives that app's window through Accessibility and private macOS calls. It is off by default and not recommended.
- Device battery reads only the devices you add. The iPhone is reached over Bluetooth Low Energy for about a second at a time.
- The Weather tab sends the chosen city's (or your current location's) coordinates to Open-Meteo. Open-Meteo's free service is for non-commercial use.
- The usage bar reads Claude Code's own sign-in from your Keychain and asks Anthropic for your usage through an undocumented endpoint, which may stop working at any time.
- This project is not made, endorsed or supported by the Boring Notch team, the Open Island authors or Anthropic. Please do not report problems with this build to them.

## Thanks

- **[Boring Notch](https://github.com/TheBoredTeam/boring.notch)** by TheBoredTeam: the notch app this is built on.
- **[Open Island](https://github.com/Octane0411/open-vibe-island)** by Octane0411 and contributors: the Claude Code and Codex hooks, session tracking and cards.
- **Claude** by Anthropic: wrote the merge and the new features together with me in Claude Code.

## Licence

GPL-3.0, the same as both original projects (see [`upstream/boring.notch/LICENSE`](upstream/boring.notch/LICENSE) and [`upstream/open-vibe-island/LICENSE`](upstream/open-vibe-island/LICENSE)). The full source is this repository.

## For developers

### Layout

- `upstream/open-vibe-island/`: Open Island (Swift package, macOS 14+, Swift 6.2). Agent hooks, bridge socket, session state, approval, question and finished cards.
- `upstream/boring.notch/`: Boring Notch (Xcode project, macOS 14+). Notch window, music, calendar, shelf, HUD, plus the kxisland code (Claude, Codex, usage, alerts, weather, devices) in `boringNotch/ClaudeIsland/`.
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

Package and install the Release build (signed with the kxisland certificate from the login keychain; `KX_SIGN_ID=-` builds ad-hoc on a Mac without it, which is fine to run but not to release):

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

# kxisland (Boring Notch kx version)

**English** | [中文](README.zh-CN.md)

> **Test build, not a stable release.** It has only been checked on my own Mac. Read the [disclaimer](#disclaimer) before installing.

kxisland is one macOS notch app made by combining [Boring Notch](https://github.com/TheBoredTeam/boring.notch) and [Open Island](https://github.com/Octane0411/open-vibe-island). The merge and the new features were written with Claude (through Claude Code).

It keeps what Boring Notch does (music, calendar, shelf, HUD) and adds:

- Claude Code permission, question and finished cards in the notch: allow, deny or answer without switching windows.
- A Claude indicator in the closed notch while Claude is working or waiting for you.
- A Claude usage bar in the closed notch: next to music, next to the Claude indicator, or on its own when the notch is idle.
- A Chinese / English interface: Settings > General > Language. English is the default.

## 📋 Roadmap

- [x] Boring Notch features: music, calendar, shelf, HUD 🎧
- [x] Claude Code permission, question and finished cards in the notch 🤖
- [x] Claude indicator in the closed notch ✨
- [x] Claude usage bar, also shown when no music is playing 📊
- [x] Chinese / English interface 🌐
- [ ] Time left until the Claude usage resets ⏱️
- [ ] Battery level of paired devices 🔋
- [ ] Quick app launcher 🚀
- [ ] Bluetooth live activity: an AirPods-style animation when a device connects 🎧
- [ ] Weather view ⛅
- [x] A new tab in the open notch with detailed Claude usage 📈
- [ ] Support for other AI coding tools 🧩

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
5. "Check for Updates" in the app does not find kx versions. Get new versions from Releases.

## Requirements

- Apple silicon Mac (the build is arm64 only).
- macOS 14 or later is the build target, but only macOS 26.6 has been tried.
- Claude Code, signed in, for the Claude features.

## Disclaimer

- This is a **test build**, not a final or stable release. Things may break or change at any time.
- It has **only been checked on my own computer** (an Apple silicon MacBook with a notch, macOS 26.6). It has not been tried on any other Mac, macOS version, display setup or Claude Code version. **It is not promised to work anywhere else.**
- The software is provided **as is, without any warranty**, as stated in sections 15 and 16 of the GPL-3.0. You use it at your own risk. I am not responsible for crashes, data loss, changed settings or any other problem it causes.
- Installing the hooks edits your Claude Code settings file (a backup is made first). Approving or denying a request in the notch has the same effect as doing it in Claude Code.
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

### Pull upstream updates

```bash
git subtree pull --prefix=upstream/open-vibe-island upstream-island main --squash
```

```bash
git subtree pull --prefix=upstream/boring.notch upstream-notch main --squash
```

<div align="center">

<img src="assets/readme/hero.svg" alt="kxisland: the MacBook notch with a Claude badge, a usage ring, music bars and short lines sliding out under the camera" width="100%">

[![Latest release](https://img.shields.io/github/v/release/LB21321610/kxisland?label=latest&color=ff8a4c)](https://github.com/LB21321610/kxisland/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/LB21321610/kxisland/total?color=5ad19a)](https://github.com/LB21321610/kxisland/releases)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Apple silicon](https://img.shields.io/badge/Apple%20silicon-only-555)
[![Licence: GPL-3.0](https://img.shields.io/badge/licence-GPL--3.0-blue)](#licence)

**English** · [中文](README.zh-CN.md)

</div>

## Hi 👋

kxisland is my notch app for the MacBook. I took [Boring Notch](https://github.com/TheBoredTeam/boring.notch) (music, calendar, shelf) and [Open Island](https://github.com/Octane0411/open-vibe-island) (Claude Code and Codex in the notch), merged them into one app, and then kept adding the things I wanted to see up there. Most of the code was written together with Claude in Claude Code.

<div align="center">
<img src="assets/readme/opening.webp" alt="The notch opens its eyes, drops its tongue and pulls the welcome window out" width="360">
</div>

So now the notch asks me for Claude's permissions, tells me when a task is done, warns me before I burn through my quota, plays my music, and tells me if it's going to rain. 🌧️

## What it does ✨

### 🤖 Claude Code & Codex

- Permission requests and questions pop out of the notch. **Allow**, **Deny**, answer, or come back **Later**.
- **Always allow** shows exactly which rule it will add, and asks you to confirm before it does.
- A small badge shows that Claude is working, even on top of the album art.
- When a task finishes, a one-line summary slides out under the camera.
- The Claude tab lists your sessions. Click one to read the last few messages as they come in.
- Codex (the command line and the desktop app) works the same way.
- 🆕 **WorkBuddy** tasks show up in the Claude tab too, with permission and finished cards. Questions it asks are answered in WorkBuddy.

### 👾 The notch buddy

<div align="center">
<img src="assets/readme/buddy.webp" alt="The notch buddy puts on headphones and plays a DJ deck, types on its laptop, then goes fishing out of the notch" width="420">
</div>

- A little 3D character lives next to the camera. Its eyes follow your pointer, and now and then it gets up to something: yo-yo, bubble gum, a bungee jump, a bit of fishing.
- **It dances to your music**, with headphones, a DJ deck and its tongue as a guitar. 🎧
- **It works along with Claude and Codex**: it hits the keys at every step they take, waits when a command takes long, and celebrates when the job is done. With music on, it does both at once.
- It knows what is going on: an umbrella when rain is coming, coffee in the morning, a nap while you are away, a white flag when your quota runs out.
- **29 medals to collect**. The first time it finishes certain acts, you earn one. Click a medal to see it large, moving and catching the light. 🏅

- **Dress it up**: a cap, round glasses, a straw hat... seven hats and glasses, given one by one over 100 days together. Skip a day and you lose nothing. Experimental. 🧢

Settings > Appearance has the medals, the skins, a preview of every act, and the switch to turn the buddy off.

#### 🐟 Little fish

<div align="center">
<img src="assets/readme/fish.webp" alt="Little fish makes a goldfish mouth with soap bubbles, puts on headphones and sings, then types on her laptop in the notch" width="420">
</div>

- The second character for your notch: a little singer with a high ponytail, pink trousers and a golden microphone.
- She has nearly 70 animations of her own: a goldfish mouth with soap bubbles, a long high note, a blown kiss, a guitar, a whole dance.
- She does the buddy's job too: she sings along to your music, types while Claude and Codex work, and hides from the lightning.
- She is free. She moves into the **skin shop** (Settings > Appearance) a day after the buddy first stands in your notch, and you can switch back whenever you like. Experimental for now.

<div align="center">
<img src="assets/readme/outfits.webp" alt="Little fish makes a goldfish mouth in a white quill hat, tosses her microphone in mirrored sunglasses, sings with a golden snake in her hair, dances in a veil and blows a kiss in a thorn crown" width="420">
</div>

- 🆕 **Dress her up**: mirrored sunglasses, a thorn crown, a golden snake, an ash veil and a big white quill hat. Five pieces of her own, given one by one over 30 days together. The sunglasses go with any of the others, and she keeps everything on while she sings, types and dances. 👒
- Both characters share one count of days, so none is lost when you switch, and each remembers its own outfit. Experimental, like the hats of the little monster.

<div align="center">
<img src="assets/readme/swap.webp" alt="The little monster reaches out of the notch, pulls Little fish in by the hand and is flung off to the right; then she does the same to it" width="420">
</div>

- 🆕 **Changing characters is a little show**: the one in the notch reaches out, tugs the other one in by the hand and gets flung off the screen. The new one stumbles, then finds its feet. 💫

### 📊 Usage

- The 5-hour and weekly quotas in the closed notch, as numbers you can read at a glance, with reset times.
- A Usage tab with both quotas, extra usage, an estimated API cost and a run-out forecast.
- The cost estimate covers **Codex** too: see Claude, Codex or the two together.
- Alerts at 80% and 95%, a sound when you run out, and a little line when the 5-hour window resets. 🔔
- **Quota record**: it keeps a history of your Claude quota, and after a week or two it tells you whether your plan fits how you actually use it. Advice only, it never changes your plan.

#### Other AI services

- See what is left at more than 30 other AI services: plans (Gemini, Grok, Kimi Code, MiniMax, GLM, GitHub Copilot, Xiaomi MiMo...), prepaid balances (DeepSeek, OpenRouter, Kimi, xAI...) and relay sites (new-api, one-api, sub2api). For the OpenAI and Claude APIs it shows this month's spending against a budget you set.
- Not on the list? Add **any address that answers with JSON** and name the field with the balance.
- Show **up to four AIs at once**, Claude and Codex included. The closed notch and the Usage tab each have their own list, and every service has its own icon.
- A balance can warn you when it falls below an amount you choose.
- Your keys stay in the Mac's Keychain and only go to the address you see in Settings. Gemini and Grok can use the login of their own command-line tools instead of a key, and DeepSeek can use the key saved in DeepSeek Harness.

Add them in Settings > AI > Usage. I don't have an account at all of these services, so most were only tested with sample answers. Some of the addresses are undocumented and could stop working any day.

### 🎵 Music

Everything Boring Notch does, plus bars that move with the real sound (macOS 14.2+) and album art that tilts toward your pointer.

### 🌦️ Weather

- A Weather tab: right now, the next 8 hours and the next 5 days (Open-Meteo, no account needed).
- **Weather alerts** under the camera: thunder, freezing rain, snow, rain, wind, cold and heat from the forecast, plus official alerts from Environment Canada and the US National Weather Service. Off by default, and every kind has its own switch.

### 🏀 Scores

- Pick your leagues and teams out of 271 leagues. The closed notch shows your team's game once it starts, or any game you pin.
- Alerts for the start, goals and scores, breaks and the final score.
- A Scores tab in the open notch with game details.

Scores come from the web interfaces behind ESPN's or Tencent Sports' own pages. You choose the main one in Settings, and the other takes over when it doesn't answer. Tencent Sports has only the score and the period, for the best known leagues: no clock and no game details. Neither is a public service, so either could stop working any day.

#### ESPN fantasy basketball

- Your own league in the Scores tab, private ones included: this round's matchups, the standings, and every player's points.
- Read only: it never changes anything in your league. You sign in on ESPN's own page (Settings > Scores), and the sign-in stays in the Mac's Keychain.
- Head-to-head points leagues only for now. This isn't an official ESPN service either.

### ✅ To-dos

See what is overdue or due today next to the music player, add a to-do and tick it off. It uses Apple Reminders, and shares its place with the calendar (Settings > Calendar and to-dos).

### 📱 Phone as a second screen

Put an iPhone on your desk and it shows a clock, music (with controls), your quota and the weather. It's a web page the Mac serves on your local network: scan a QR code, add it to the Home Screen, and allow it on the Mac. Everything it sends is encrypted. Off by default (Settings > Phone).

### 🔋 Devices

Battery of your iPhone and AirPods (left, right and case), with a line when they connect or get low.

### 🧰 The rest

Calendar and reminders, the shelf, the HUD, the camera mirror, a Chinese / English interface, and updates straight from this repo's Releases. **Settings > Get started** lists every permission the app can use, in one place.

A Settings window with search and a live preview, and you choose which tabs and icons the open notch shows, and in what order the tabs go.

The notch has a character. It opens the first launch by pulling the welcome window out with its tongue; after an update you see it once, and your settings stay. Click to skip.

## Install 🚀

1. Grab the `.dmg` from [Releases](https://github.com/LB21321610/kxisland/releases/latest).
2. Drag **kxisland.app** into **Applications**. If you have **Boring Notch.app** there (the original, or kxisland kx.21 and earlier), quit it and move it to the Trash: both use the same bundle ID, so your settings carry over, but they can't run together.
3. The app isn't notarized, so macOS blocks it the first time. Click **Open Anyway** in System Settings > Privacy & Security, or run:

   ```bash
   xattr -dr com.apple.quarantine "/Applications/kxisland.app"
   ```

4. Open the app, say hi to the notch, then go through **Settings > Get started**: work down the list (Claude hooks first).

That's it. From then on it checks for updates once a day and asks before installing. 🎉

**You need**: an Apple silicon Mac, macOS 14 or later (I've only run it on macOS 26), and Claude Code and/or Codex for the AI parts.

## Before you install ⚠️

- I've only tested it on **my own MacBook** and its built-in screen. It may not work on yours, and it comes **as is, with no warranty** (GPL-3.0, sections 15 and 16).
- Installing the hooks edits `~/.claude/settings.json`, `~/.codex/hooks.json` and `~/.codex/config.toml`, and for WorkBuddy `~/.workbuddy/settings.json`. A backup is saved first.
- Usage comes from an undocumented Anthropic endpoint that could stop working any day. When the Keychain can't be read, the app briefly runs Claude Code in the background to read `/usage` (you can turn this off in Settings > AI).
- This isn't made or supported by the Boring Notch team, the Open Island authors or Anthropic, so please don't send them bugs from this build.

## What's new 🗞️

**kx.23.2** (this release)

- 👒 Little fish can be dressed up: five pieces of her own, from mirrored sunglasses to a white quill hat
- 💫 A new animation when you change characters: the old one pulls the new one into the notch and is flung off

<details>
<summary>Older versions</summary>

- **kx.23.1**: Little fish and the skin shop, hats and glasses for the little monster, WorkBuddy tasks in the notch, more than 30 bugs fixed, the notch stays on your tab for 10 seconds after it closes, a smaller download.
- **kx.23**: the notch buddy with 29 medals, the cost estimate covers Codex too, the quota as large numbers in the closed notch, the calendar, to-dos and Scores on from the start.
- **kx.22**: the new name, kxisland (it used to install as Boring Notch), to-dos, ESPN fantasy basketball, up to four AIs at once, whole commands in Claude and Codex requests, volume and brightness bars you can drag.
- **kx.21**: more than 30 other AI services (plans, balances and relay sites), scores from Tencent Sports, fixes for scores and the Keychain.
- **kx.20**: a new opening and app icon, scores, a new Settings window, choosing and reordering the tabs, two more rounds of code review fixes. It came straight after kx.17.
- **kx.17**: phone second screen, weather alerts, quota record and plan suggestion, quota rings, Always allow, Settings > Get started, fixes from a full code review.
- **kx.16**: speed pass. The closed notch went from about 10-13% CPU to about 0.5%, and hooks from about 143 ms to 4 ms.
- **kx.15**: run-out forecast, a second alert at 95%, the reset line, and one fixed signing certificate so macOS keeps permissions across updates.
- **kx.14**: album art tilts toward the pointer.
- **kx.13**: Codex sessions, cards and usage; usage alerts.
- **kx.12**: audio bars that follow the music; Claude conversations in the notch.
- **kx.11**: the Keychain prompt stops coming back after each Claude login renewal.
- **kx.10**: first official release.
- **kx.5 – kx.9**: weather, device battery, self-update, reading usage through Claude Code.
- **kx.1 – kx.4**: the merge, the usage bar and Usage tab, first code review.

Full notes for each version are on the [Releases](https://github.com/LB21321610/kxisland/releases) page.

</details>

### Maybe next 🛣️

- [ ] More AI coding tools 🧩

## Thanks 🙏

- **[Boring Notch](https://github.com/TheBoredTeam/boring.notch)** by TheBoredTeam, the notch app this is built on.
- **[Open Island](https://github.com/Octane0411/open-vibe-island)** by Octane0411 and contributors, for the Claude Code and Codex hooks, sessions and cards.
- **Claude** by Anthropic, who wrote most of this with me in Claude Code. 🤖
- More credits in [CREDITS.md](CREDITS.md).

## Licence

GPL-3.0, same as both original projects ([Boring Notch](upstream/boring.notch/LICENSE), [Open Island](upstream/open-vibe-island/LICENSE)). The full source is right here.

<details>
<summary>🛠️ For developers</summary>

**Layout**

- `upstream/open-vibe-island/`: Open Island (Swift package). Agent hooks, bridge socket, session state, cards.
- `upstream/boring.notch/`: Boring Notch (Xcode project), plus everything kxisland adds in `boringNotch/ClaudeIsland/`.
- `tools/dev/`: test, package, install and release scripts.

Both upstreams are squashed `git subtree` imports (remotes `upstream-island` and `upstream-notch`).

**Build**

```bash
cd upstream/open-vibe-island && swift build
```

```bash
cd upstream/boring.notch && xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration Debug -destination 'platform=macOS' CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM="" build
```

**Install a Release build** (signed with the kxisland certificate; `KX_SIGN_ID=-` builds ad-hoc on a Mac without it):

```bash
bash tools/dev/install.sh
```

**Publish an update** (commit and push first; needs the Sparkle key in the login keychain):

```bash
bash tools/dev/release.sh path/to/notes.md
```

**Pull upstream changes**

```bash
git subtree pull --prefix=upstream/open-vibe-island upstream-island main --squash
```

```bash
git subtree pull --prefix=upstream/boring.notch upstream-notch main --squash
```

</details>

# kxisland

Goal: one macOS notch app that shows the Boring Notch features (music, calendar, shelf, HUD) while idle or while Claude is working, and pops out the Open Island agent surfaces (approval, question, completion) when Claude needs you.

Both upstreams are GPL-3.0, so the combined app must also be GPL-3.0.

## Layout

- `upstream/open-vibe-island/` - Open Island (Swift package, macOS 14+, Swift 6.2). Agent hooks, bridge socket, session state, approval/question/completion cards.
- `upstream/boring.notch/` - Boring Notch (Xcode project, macOS 14+). Notch window, music, calendar, shelf, HUD.

Both are squashed `git subtree` imports. Remotes: `upstream-island`, `upstream-notch`.

## Build

```bash
cd upstream/open-vibe-island && swift build
```

```bash
cd upstream/boring.notch && xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration Debug -destination 'platform=macOS' CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM="" build
```

## Pull upstream updates

```bash
git subtree pull --prefix=upstream/open-vibe-island upstream-island main --squash
```

```bash
git subtree pull --prefix=upstream/boring.notch upstream-notch main --squash
```

## Plan

See `docs/integration-plan.md`.

# The website: kxisland on a make-believe Mac

A page that lets visitors try kxisland in the browser. Plain HTML, CSS and JavaScript: nothing to install, nothing to build, and it can be served from any folder (GitHub Pages included).

```bash
python3 -m http.server 8931 --directory site
```

- `js/store.js`: the settings, with the app's own defaults. `js/state.js`: what is going on (made-up data).
- `js/notch.js` and `js/views.js`: the notch. Sizes, springs and the order of importance are those of `ContentView.swift`.
- `js/buddy.js`: the character, from the app's own clips and pictures.
- `js/pages.js` and `js/settings.js`: the Settings window. Rows with `real` only work on a real Mac.
- `js/desktop.js`: menu bar, Control Centre, Spotlight and the files on the desktop. `js/scenes.js`: what the Try It panel sets off.
- `js/dock.js`: the Dock. While the pointer sweeps over it, its icons move by transforms in one animation frame loop; no CSS transition may be put on their size, because every pointer move would start it again and the icons would not grow until the pointer stops.
- `js/windows.js`: windows, Stage Manager. `js/motion.js`: springs, the genie into the Dock, confetti and the like.
- `js/apps/`: one file for each app in the Dock. `js/shots.js`: the pictures in Photos. `js/files.js`: what is in the folders.
- `js/eggs.js`: the list of what is hidden. `found('id')` counts one; what has been found is kept in the visitor's browser.

Once a change to `site/` is on `main` at GitHub, `.github/workflows/pages.yml` publishes it at https://lb21321610.github.io/kxisland/.

After changing texts that come from the app, run `site/tools/strings.py`. After changing the character's clips, delete the old ones in `site/media/clips` or `site/media/loops` and run `site/tools/build-media.sh` (macOS, needs ffmpeg and cwebp).

The icons and wallpapers were drawn for this page: Apple's may not be used on a website.

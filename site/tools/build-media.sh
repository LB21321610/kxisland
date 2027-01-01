#!/bin/bash
# Rebuilds site/media from the app's own character files.
# Needs macOS (avconvert reads HEVC with alpha), ffmpeg with libvpx-vp9 and libwebp, and cwebp.
set -euo pipefail
cd "$(dirname "$0")/../.."
src=upstream/boring.notch/boringNotch/ClaudeIsland/Mascot
out=site/media
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$out/clips" "$out/loops"

both="swap_in swap_out tune_in tune_out tune_guitar tune_dj tune_record work_in work_out work_spark work_idea jam_on jam_off jam_open jam_close cheer wave gum dizzy flag plug music rain_in rain_out rain_drink"
buddy="yoyo fish bungee dangle lick"
gem="goldfish highnote mictoss"

clip() {
  local name=$1
  [ -f "$out/clips/$name.webm" ] && return
  # Safari plays the app's own file; every other browser needs VP9 for the transparency.
  cp "$src/$name.mov" "$out/clips/$name.mov"
  avconvert --source "$src/$name.mov" --output "$tmp/$name.mov" --preset PresetAppleProRes4444LPCM >/dev/null
  ffmpeg -v error -y -i "$tmp/$name.mov" -an -c:v libvpx-vp9 -pix_fmt yuva420p -crf 30 -b:v 0 -row-mt 1 -deadline good -cpu-used 1 -auto-alt-ref 0 "$out/clips/$name.webm"
  rm "$tmp/$name.mov"
}
export -f clip; export src out tmp
{
  for act in $both; do echo "buddy_$act"; echo "gem_$act"; done
  for act in $buddy; do echo "buddy_$act"; done
  for act in $gem; do echo "gem_$act"; done
} | xargs -P 4 -I{} bash -c 'set -euo pipefail; clip "$1"' _ {}

# The moving pictures on the medals: Live Photos in the Photos app. The still is from their middle.
loop() {
  local name=$1
  [ -f "$out/loops/$name.webm" ] && return
  cp "$src/medal_loop_$name.mov" "$out/loops/$name.mov"
  avconvert --source "$src/medal_loop_$name.mov" --output "$tmp/loop_$name.mov" --preset PresetAppleProRes4444LPCM >/dev/null
  ffmpeg -v error -y -i "$tmp/loop_$name.mov" -an -c:v libvpx-vp9 -pix_fmt yuva420p -crf 34 -b:v 0 -row-mt 1 -deadline good -cpu-used 2 -auto-alt-ref 0 "$out/loops/$name.webm"
  ffmpeg -v error -y -ss 0.9 -i "$tmp/loop_$name.mov" -frames:v 1 "$tmp/loop_$name.png"
  cwebp -quiet -q 86 -alpha_q 100 "$tmp/loop_$name.png" -o "$out/loops/$name.webp"
  rm "$tmp/loop_$name.mov"
}
export -f loop
echo bungee cold dizzy fireworks fish flag fly grand heat lift lowbat music rain_drink santa snow_heap wind work_smoke | xargs -n 1 -P 6 bash -c 'set -euo pipefail; loop "$1"' _

for skin in buddy gem; do
  for picture in standing umbrella pupils lids; do cwebp -quiet -lossless "$src/${skin}_$picture.png" -o "$out/${skin}_$picture.webp"; done
  for reel in tune_groove tapL tapR jam_nodL jam_nodR jam_tapL jam_tapR; do cwebp -quiet -q 88 -alpha_q 100 "$src/${skin}_reel_$reel.png" -o "$out/${skin}_reel_$reel.webp"; done
done
cwebp -quiet -lossless "$src/gem_eyemask.png" -o "$out/gem_eyemask.webp"
cwebp -quiet -q 88 -alpha_q 100 "$src/gem_reel_stand_idle.png" -o "$out/gem_reel_stand_idle.webp"
cwebp -quiet -q 90 -alpha_q 100 "$src/buddy_shop_monster.png" -o "$out/shop_buddy.webp"
cwebp -quiet -q 90 -alpha_q 100 "$src/gem_shop_singer.png" -o "$out/shop_gem.webp"
cwebp -quiet -q 90 -alpha_q 100 -resize 256 256 assets/icon/kxisland-icon-1024.png -o "$out/icon.webp"
# Where the eyes are in every frame of a reel, only for the reels above.
python3 - "$src" "$out/reels.json" <<'PY'
import json, sys
src, out = sys.argv[1:]
keep = ["tune_groove", "tapL", "tapR", "jam_nodL", "jam_nodR", "jam_tapL", "jam_tapR", "stand_idle"]
both = {}
for skin in ("buddy", "gem"):
    all = json.load(open(f"{src}/{skin}_reels.json"))
    both[skin] = {"reels": {k: all["reels"][k] for k in keep if k in all["reels"]}, "poses": all["poses"], "eyes": all.get("eyes")}
json.dump(both, open(out, "w"), separators=(",", ":"))
PY
du -sh "$out"

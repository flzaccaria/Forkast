#!/usr/bin/env bash
# Converte il video di readme-gif.demo.ts nella GIF del README.
#   demo/make-gif.sh [uscita.gif]   (default: docs/screenshots/demo.gif)
# Richiede ffmpeg (o FFMPEG=<percorso>) e node. Legge demo/out/marks.json.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
out="${1:-$root/docs/screenshots/demo.gif}"
read -r video inizio fine < <(node -e '
  const m = require(process.argv[1]);
  console.log(m.video, m.inizio, m.fine);' "$here/out/marks.json")
# 12 fps e 320 px di larghezza: leggibile accanto agli screenshot (250 px) e
# qualche MB per ~40 s. Palette calcolata sul video stesso, dithering leggero.
"${FFMPEG:-ffmpeg}" -v error -y -ss "$inizio" -to "$fine" -i "$video" -vf \
  "fps=12,scale=320:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle" \
  -loop 0 "$out"
ls -l "$out"

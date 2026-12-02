#!/usr/bin/env bash
# Regenerates Packaging/AppIcon.icns from Packaging/AppIcon.svg.
# Renders the SVG with headless Google Chrome (transparent background), then scales it with sips.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/page.html" <<EOF
<!doctype html><html><head><style>html,body{margin:0;background:transparent}img{display:block}</style></head>
<body><img src="file://$ROOT/Packaging/AppIcon.svg" width="1024" height="1024"></body></html>
EOF
"$CHROME" --headless=new --disable-gpu --hide-scrollbars --default-background-color=00000000 \
  --force-device-scale-factor=1 --window-size=1024,1024 \
  --screenshot="$WORK/icon_1024.png" "file://$WORK/page.html" >/dev/null 2>&1

SET="$WORK/AppIcon.iconset"
mkdir -p "$SET"
for size in 16 32 128 256 512; do
  sips -z $size $size "$WORK/icon_1024.png" --out "$SET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z $double $double "$WORK/icon_1024.png" --out "$SET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o "$ROOT/Packaging/AppIcon.icns"
echo "wrote $ROOT/Packaging/AppIcon.icns"

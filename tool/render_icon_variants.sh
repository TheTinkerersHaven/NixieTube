#!/usr/bin/env bash
# Renders the launcher icon's hue variants.
#
# Android cannot repaint a launcher icon at runtime, so the accent-following
# icon (lib/sys/app_icon.dart) works by shipping one adaptive icon per hue
# bucket and switching activity-alias entries. This script draws those
# buckets from the app's mark — the same 4-sided cookie and play glyph the
# tray icon and the main icon use — for every density.
#
# The neutral base icon comes from `dart run flutter_launcher_icons`
# (assets/icon/app_icon*.png). Run both after changing the mark:
#
#   dart run flutter_launcher_icons
#   tool/render_icon_variants.sh
#
# Requires rsvg-convert (librsvg).
set -euo pipefail

cd "$(dirname "$0")/.."
RES=android/app/src/main/res
COOKIE='M230.389 50.473C293.109 23.2328 356.767 86.8908 329.527 149.611L325.023 159.981C316.707 179.13 316.707 200.87 325.023 220.019L329.527 230.389C356.767 293.109 293.109 356.767 230.389 329.527L220.019 325.023C200.87 316.707 179.13 316.707 159.981 325.023L149.611 329.527C86.8908 356.767 23.2328 293.109 50.473 230.389L54.9768 220.019C63.2934 200.87 63.2934 179.13 54.9768 159.981L50.473 149.611C23.2328 86.8908 86.8908 23.2328 149.611 50.473L159.981 54.9768C179.13 63.2934 200.87 63.2934 220.019 54.9768L230.389 50.473Z'
GLYPH='M598.13 543Q645.12 512 598.13 481L451.47 384.28Q404.48 353.28 404.48 409.6L404.48 614.4Q404.48 670.72 451.47 639.72Z'
# Same buckets the Dart side rounds to: 45° apart. Bucket zero is the
# app's YouTube red; the other buckets keep the muted HLS(0.36, 0.62) set.
COLORS=(FF0000 957823 5C9523 23953F 239595 233F95 5C2395 952378)
# density:legacy px:adaptive (foreground) px
DENSITIES=(mdpi:48:108 hdpi:72:162 xhdpi:96:216 xxhdpi:144:324 xxxhdpi:192:432)

render() { rsvg-convert -w "$2" -h "$2" -o "$3" /dev/stdin <<<"$1"; }

for i in "${!COLORS[@]}"; do
  color="#${COLORS[$i]}"
  for entry in "${DENSITIES[@]}"; do
    dir=${entry%%:*}
    legacy=${entry#*:}; legacy=${legacy%%:*}
    adaptive=${entry##*:}
    mkdir -p "$RES/mipmap-$dir" "$RES/drawable-$dir"
    # Adaptive foreground: the mark at 72% of the canvas, transparent.
    fg=$(printf '%s' "<svg xmlns='http://www.w3.org/2000/svg' width='1024' height='1024' viewBox='0 0 1024 1024'>
  <g transform='translate(512,512) scale(0.72) translate(-512,-512)'>
    <g transform='translate(22.1,22.1) scale(2.578)'><path fill='$color' d='$COOKIE'/></g>
    <path fill='#FFFFFF' d='$GLYPH'/>
  </g>
</svg>")
    render "$fg" "$adaptive" "$RES/drawable-$dir/ic_launcher_foreground_hue$i.png"
    # Legacy square (API 21-25): the same mark on the white plate.
    full=$(printf '%s' "<svg xmlns='http://www.w3.org/2000/svg' width='1024' height='1024' viewBox='0 0 1024 1024'>
  <rect width='1024' height='1024' fill='#FFFFFF'/>
  <g transform='translate(22.1,22.1) scale(2.578)'><path fill='$color' d='$COOKIE'/></g>
  <path fill='#FFFFFF' d='$GLYPH'/>
</svg>")
    render "$full" "$legacy" "$RES/mipmap-$dir/ic_launcher_hue$i.png"
  done
  cat > "$RES/mipmap-anydpi-v26/ic_launcher_hue$i.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
  <background android:drawable="@color/ic_launcher_background" />
  <foreground>
    <inset android:drawable="@drawable/ic_launcher_foreground_hue$i" android:inset="16%" />
  </foreground>
  <monochrome>
    <inset android:drawable="@drawable/ic_launcher_monochrome" android:inset="16%" />
  </monochrome>
</adaptive-icon>
XML
done
echo "rendered ${#COLORS[@]} icon variants"

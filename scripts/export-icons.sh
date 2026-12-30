#!/usr/bin/env bash
set -euo pipefail

# Re-export all PNG and ICO icon sizes from the vector SVGs in docs/assets/.
# Requires: rsvg-convert (librsvg) and magick (ImageMagick).

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ASSETS_DIR="${ROOT_DIR}/docs/assets"
ICONS_DIR="${ASSETS_DIR}/icons"
WEB_DIR="${ROOT_DIR}/web"

mkdir -p "${ICONS_DIR}"

# 1. Transparent logo PNGs (from docs/assets/logo.svg)
for s in 128 256 512 1024; do
  rsvg-convert -w "${s}" -h "${s}" "${ASSETS_DIR}/logo.svg" -o "${ICONS_DIR}/logo-${s}.png"
done

# 2. Favicon & PWA PNGs (from docs/assets/icons/favicon.svg)
for s in 16 32 48 64 128 180 192 512; do
  rsvg-convert -w "${s}" -h "${s}" "${ICONS_DIR}/favicon.svg" -o "${ICONS_DIR}/favicon-${s}.png"
done

# Multi-size favicon.ico (16, 32, 48)
magick "${ICONS_DIR}/favicon-16.png" "${ICONS_DIR}/favicon-32.png" "${ICONS_DIR}/favicon-48.png" "${ICONS_DIR}/favicon.ico"

# 3. Rounded App Icon badges (light & dark)
for theme in light dark; do
  for s in 256 512 1024; do
    rsvg-convert -w "${s}" -h "${s}" "${ICONS_DIR}/app-icon-${theme}.svg" -o "${ICONS_DIR}/app-icon-${theme}-${s}.png"
  done
done

# 4. Sync web console favicons
cp "${ICONS_DIR}/favicon.svg" "${WEB_DIR}/favicon.svg"
cp "${ICONS_DIR}/favicon.ico" "${WEB_DIR}/favicon.ico"
cp "${ICONS_DIR}/favicon-180.png" "${WEB_DIR}/apple-touch-icon.png"

echo "Exported all icon assets to ${ICONS_DIR} and synced ${WEB_DIR}."

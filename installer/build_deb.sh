#!/usr/bin/env bash
set -euo pipefail
umask 022

# Packages the Flutter Linux desktop release bundle into a Debian (.deb) installer.
# Usage:
#   bash installer/build_deb.sh [version] [output_dir] [arch]
# Example:
#   flutter build linux --release --target lib/main_desktop.dart
#   bash installer/build_deb.sh 1.0.5 dist/linux amd64

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

VERSION="${1:-}"
if [[ -z "$VERSION" ]]; then
  VERSION="$(sed -n 's/^version:[[:space:]]*\([^+[:space:]]*\).*/\1/p' "${REPO_ROOT}/pubspec.yaml" | head -n 1 | tr -d '\r')"
fi
if [[ -z "$VERSION" ]]; then
  echo "Could not determine application version." >&2
  exit 1
fi

OUTPUT_DIR="${2:-${REPO_ROOT}/dist/linux}"
ARCH="${3:-amd64}"

case "$ARCH" in
  amd64) FLUTTER_ARCH="x64" ;;
  arm64) FLUTTER_ARCH="arm64" ;;
  *)
    echo "Unsupported Debian architecture: $ARCH (expected amd64 or arm64)" >&2
    exit 1
    ;;
esac

BUNDLE_DIR="${REPO_ROOT}/build/linux/${FLUTTER_ARCH}/release/bundle"
if [[ ! -x "${BUNDLE_DIR}/bears_video" ]]; then
  echo "Linux release bundle not found at ${BUNDLE_DIR}. Run 'flutter build linux --release --target lib/main_desktop.dart' first." >&2
  exit 1
fi

STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

APP_DIR="${STAGE_DIR}/opt/bears-video"
mkdir -p \
  "${STAGE_DIR}/DEBIAN" \
  "${APP_DIR}" \
  "${STAGE_DIR}/usr/bin" \
  "${STAGE_DIR}/usr/share/applications" \
  "${STAGE_DIR}/usr/share/icons/hicolor/192x192/apps" \
  "${STAGE_DIR}/usr/share/pixmaps"
chmod 0755 "${STAGE_DIR}" "${STAGE_DIR}/DEBIAN"
find "${STAGE_DIR}" -type d -exec chmod 0755 {} +

cp -a "${BUNDLE_DIR}/." "${APP_DIR}/"
chmod 0755 "${APP_DIR}/bears_video"
ln -s "/opt/bears-video/bears_video" "${STAGE_DIR}/usr/bin/bears-video"

ICON_SRC="${REPO_ROOT}/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png"
if [[ -f "$ICON_SRC" ]]; then
  install -m 0644 "$ICON_SRC" "${STAGE_DIR}/usr/share/icons/hicolor/192x192/apps/bears-video.png"
  install -m 0644 "$ICON_SRC" "${STAGE_DIR}/usr/share/pixmaps/bears-video.png"
fi

cat > "${STAGE_DIR}/usr/share/applications/com.bearsof.bears_video.desktop" <<'EOF'
[Desktop Entry]
Version=1.0
Type=Application
Name=Bears Video
GenericName=Video Player
Comment=Bears video browsing and playback application
Exec=/opt/bears-video/bears_video %U
Icon=bears-video
Terminal=false
Categories=AudioVideo;Video;Player;
StartupNotify=true
StartupWMClass=com.bearsof.bears_video
EOF
chmod 0644 "${STAGE_DIR}/usr/share/applications/com.bearsof.bears_video.desktop"

INSTALLED_SIZE="$(du -sk "${STAGE_DIR}/opt" "${STAGE_DIR}/usr" | awk '{sum += $1} END {print sum}')"
DEB_VERSION="${VERSION}"

cat > "${STAGE_DIR}/DEBIAN/control" <<EOF
Package: bears-video
Version: ${DEB_VERSION}
Section: video
Priority: optional
Architecture: ${ARCH}
Maintainer: Bears <bearsof@icloud.com>
Installed-Size: ${INSTALLED_SIZE}
Depends: libgtk-3-0t64 | libgtk-3-0, libmpv2 | libmpv1, libepoxy0, libasound2t64 | libasound2, liblzma5, libstdc++6
Description: Bears Video desktop player
 Bears video browsing and playback application for Linux desktop.
EOF
chmod 0644 "${STAGE_DIR}/DEBIAN/control"

cat > "${STAGE_DIR}/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
exit 0
EOF
chmod 0755 "${STAGE_DIR}/DEBIAN/postinst"

cat > "${STAGE_DIR}/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
exit 0
EOF
chmod 0755 "${STAGE_DIR}/DEBIAN/postrm"

mkdir -p "$OUTPUT_DIR"
OUTPUT_FILE="${OUTPUT_DIR}/BearsVideo-${VERSION}-linux-${ARCH}.deb"
dpkg-deb --root-owner-group --build "$STAGE_DIR" "$OUTPUT_FILE"
dpkg-deb --info "$OUTPUT_FILE"
ls -lh "$OUTPUT_FILE"

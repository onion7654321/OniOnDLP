#!/usr/bin/env bash
set -euo pipefail
version="$1"
test "$(uname -m)" = x86_64
test -x dist/OniOnDLP/OniOnDLP
command -v desktop-file-validate >/dev/null
desktop-file-validate packaging/oniondlp.desktop
mkdir -p release build
stage=build/deb-stage
rm -rf "$stage"
mkdir -p "$stage/DEBIAN" "$stage/opt/oniondlp" "$stage/usr/bin" "$stage/usr/share/applications" "$stage/usr/share/pixmaps"
cp -a dist/OniOnDLP/. "$stage/opt/oniondlp/"
cp packaging/oniondlp.desktop "$stage/usr/share/applications/"
cp assets/logo.png "$stage/usr/share/pixmaps/oniondlp.png"
ln -s /opt/oniondlp/OniOnDLP "$stage/usr/bin/oniondlp"
cat > "$stage/DEBIAN/control" <<EOF
Package: oniondlp
Version: $version
Architecture: amd64
Maintainer: OniOnDLP <https://github.com/onion7654321/OniOnDLP>
Depends: libgtk-3-0, libmpv1, libsecret-1-0, ffmpeg
Description: Desktop media downloader
EOF
dpkg-deb --root-owner-group --build "$stage" "release/OniOnDLP-$version-Linux-amd64.deb"
appdir=build/OniOnDLP.AppDir
rm -rf "$appdir"
mkdir -p "$appdir/usr/bin"
cp -a dist/OniOnDLP/. "$appdir/usr/bin/"
cp packaging/oniondlp.desktop "$appdir/"
ln -s OniOnDLP "$appdir/usr/bin/oniondlp"
cp assets/logo.png "$appdir/oniondlp.png"
cat > "$appdir/AppRun" <<'EOF'
#!/bin/sh
HERE=$(dirname "$(readlink -f "$0")")
exec "$HERE/usr/bin/OniOnDLP" "$@"
EOF
chmod +x "$appdir/AppRun"
ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 appimagetool "$appdir" "release/OniOnDLP-$version-Linux-x86_64.AppImage"
tar -czf "release/OniOnDLP-$version-Linux-x64.tar.gz" -C dist OniOnDLP

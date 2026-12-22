#!/usr/bin/env bash
# Krijon instaluesin .deb dhe arkivin .tar.gz nga build/linux/x64/release/bundle
set -euo pipefail
cd "$(dirname "$0")/.."
v=$(sed -n 's/^version: *\([0-9.]*\).*/\1/p' pubspec.yaml)
out=build/installers; root=$(mktemp -d)
mkdir -p "$out" "$root"/{DEBIAN,opt/marketetos,usr/bin,usr/share/applications,usr/share/icons/hicolor/512x512/apps}
cp -r build/linux/x64/release/bundle/. "$root/opt/marketetos/"
ln -s /opt/marketetos/marketetos "$root/usr/bin/marketetos"
cp assets/icon-512.png "$root/usr/share/icons/hicolor/512x512/apps/marketetos.png"
cat > "$root/usr/share/applications/com.marketetos.app.desktop" <<D
[Desktop Entry]
Type=Application
Name=MarketetOS
Comment=Arka, stoku dhe financat e marketit
Exec=/opt/marketetos/marketetos
Icon=marketetos
StartupWMClass=com.marketetos.app
Categories=Office;Finance;
D
cat > "$root/DEBIAN/control" <<D
Package: marketetos
Version: $v
Architecture: amd64
Maintainer: MarketetOS <info@marketetos.invalid>
Depends: libgtk-3-0 | libgtk-3-0t64, libstdc++6, xdg-utils
Section: misc
Priority: optional
Description: Program per markete: arka, stoku, furnizimi dhe raportet
D
chmod -R u=rwX,go=rX "$root"
dpkg-deb --root-owner-group -Zxz --build "$root" "$out/MarketetOS-$v-linux.deb"
tar -C build/linux/x64/release --transform 's/^bundle/MarketetOS/' -czf "$out/MarketetOS-$v-linux.tar.gz" bundle
rm -rf "$root"; ls -lh "$out"

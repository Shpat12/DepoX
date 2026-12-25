#!/usr/bin/env bash
# Paketa e serverit pa kod burimor: paketo.sh <marketetos.jar> <versioni> <dosja ku del>. E shkarkon perditeso.ps1.
set -euo pipefail
jar=$(realpath "$1") v=$2 root=$(cd "$(dirname "$0")/../.." && pwd); mkdir -p "$3"; out=$(realpath "$3")
[[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir -p "$t/p/server/native" "$t/x"
# Nga biblioteka e leximit të fotove mbahen vetëm pjesët për Linux: 45 MB në vend të 140.
lib=$(unzip -Z1 "$jar" 'BOOT-INF/lib/onnxruntime-*.jar')
(cd "$t/x" && unzip -q "$jar" "$lib" && mkdir l && cd l && unzip -q "../$lib")
mv "$t/x/l/ai/onnxruntime/native/linux-x64" "$t/p/server/native/amd64"
mv "$t/x/l/ai/onnxruntime/native/linux-aarch64" "$t/p/server/native/arm64"
rm -rf "$t/x/l/ai/onnxruntime/native"
(cd "$t/x/l" && rm "../$lib" && zip -q -r -X "../$lib" .)
cp "$jar" "$t/p/server/marketetos.jar"
(cd "$t/x" && zip -q -0 "$t/p/server/marketetos.jar" "$lib") # Spring i kërkon bibliotekat të pakompresuara
cd "$root"
cp compose.yml .env.example perditeso.ps1 perditeso.bat "$t/p/"
cp deploy/paketa/Dockerfile deploy/paketa/.dockerignore "$t/p/"
mkdir "$t/p/deploy" && find deploy -maxdepth 1 -type f -exec cp {} "$t/p/deploy/" \;
echo "$v" > "$t/p/VERSIONI.txt"
rm -f "$out/MarketetOS-$v-server.zip"
(cd "$t/p" && zip -q -r -X "$out/MarketetOS-$v-server.zip" .)
ls -l "$out/MarketetOS-$v-server.zip"

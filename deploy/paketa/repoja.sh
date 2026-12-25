#!/usr/bin/env bash
# Repoja publike e instaluesve duhet të ketë së paku një skedar para versionit të parë. GH_TOKEN: token-i i saj.
set -euo pipefail
r="$GITHUB_REPOSITORY_OWNER/MarketetOS-shkarkime"
gh api "repos/$r/contents/README.md" >/dev/null 2>&1 && exit 0
text='# MarketetOS

Instaluesit e programit MarketetOS për Windows, Android dhe serverin. Shkarkohen te [Releases](../../releases).

Tel. 043 505 299
'
gh api -X PUT "repos/$r/contents/README.md" -f message='Instaluesit e MarketetOS' -f content="$(printf '%s' "$text" | base64 -w0)" >/dev/null
echo "README u shtua te $r"; sleep 3

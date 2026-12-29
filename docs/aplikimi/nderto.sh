#!/bin/sh
# Ndërton një dokument si DOCX dhe PDF: nderto.sh pershkrimi|manuali DOSJA-E-PAMJEVE DALJA
# Pamjet i bën app/integration_test/manuali_test.dart. Dy kalime: PDF-ja e parë tregon në cilën faqe bie çdo pjesë.
set -eu
here=$(cd "$(dirname "$0")" && pwd); d=$1; export PAMJET=$2; out=$3; emri=${4:-$d}; t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
pdf() { soffice --headless "-env:UserInstallation=file://$t/lo" --convert-to pdf --outdir "$t" "$t/$emri.docx" >/dev/null 2>&1; }
node "$here/$d.js" "$t/$emri.docx"; pdf
python3 - "$t/$emri.pdf" "$here/$d.js" "$t/faqet.json" <<'P'
import json, re, subprocess, sys
pages = subprocess.check_output(['pdftotext', '-layout', sys.argv[1], '-']).decode().split('\f')
out = {}
for t in re.findall(r"h1\('((?:[^'\\]|\\.)*)'\)", open(sys.argv[2]).read()):
    t = t.replace("\\'", "'")
    for n, p in enumerate(pages, 1):
        if n > 2 and any(l.strip() == t for l in p.split('\n')): out[t] = n; break
    else: sys.exit('Nuk u gjet: ' + t)
json.dump(out, open(sys.argv[3], 'w'))
P
FAQET="$t/faqet.json" node "$here/$d.js" "$t/$emri.docx"; zip -qd "$t/$emri.docx" '*/' >/dev/null 2>&1 || true; pdf
mv "$t/$emri.docx" "$t/$emri.pdf" "$out/"

#!/usr/bin/env python3
"""Faqe e rreme versionesh për provën e përditësimit: faqja.py <porta> <adresa si e sheh aplikacioni> lista=platforma-versioni=skedari …
P.sh. faqja.py 8099 http://10.0.2.2:8099 releases=android-9.9.9=b.apk releases-gabim=android-9.9.8=c.apk"""
import collections, hashlib, http.server, json, os, sys, urllib.parse

port, seen, lists, files = int(sys.argv[1]), sys.argv[2], collections.defaultdict(list), {}
for x in sys.argv[3:]:
    where, tag, path = x.split('=')
    data = open(path, 'rb').read()
    name = f"MarketetOS-{tag.split('-')[1]}-{'windows.exe' if tag.startswith('windows') else 'android.apk'}"
    url = f'/download/{tag}/{name}'
    files[url] = data
    lists['/' + where].append({'tag_name': tag, 'draft': False, 'prerelease': False, 'body': 'Niveli i serverit: 5', 'assets': [
        {'name': name, 'size': len(data), 'digest': 'sha256:' + hashlib.sha256(data).hexdigest(), 'browser_download_url': seen + url}]})


class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        p = urllib.parse.urlparse(self.path).path
        b = json.dumps(lists[p]).encode() if p in lists else files.get(p)
        self.send_response(200 if b is not None else 404)
        self.send_header('Content-Length', str(len(b or b'')))
        self.end_headers()
        self.wfile.write(b or b'')


http.server.ThreadingHTTPServer(('0.0.0.0', port), H).serve_forever()

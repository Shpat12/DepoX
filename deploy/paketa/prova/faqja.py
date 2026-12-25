"""Faqe e rreme versionesh për provën e perditeso.ps1: faqja.py <dosja me paketa>; skedari «lista» thotë cilat versione shihen, «prish» jep shumë të gabuar."""
import http.server,json,hashlib,sys,os
d=sys.argv[1]; P=8098
def rel():
    o=[]
    for f in sorted(os.listdir(d)):
        if f.endswith('.zip') and f.split('-')[1] in open(d+'/lista').read().split():
            v=f.split('-')[1]; b=open(f'{d}/{f}','rb').read(); h=hashlib.sha256(b).hexdigest()
            if os.path.exists(d+'/prish'): h='0'*64
            o.append({'tag_name':'server-'+v,'draft':False,'prerelease':False,'assets':[{'name':f,'digest':'sha256:'+h,'browser_download_url':f'http://localhost:{P}/download/server-{v}/{f}'}]})
    return o+[{'tag_name':'windows-9.9.9','draft':False,'prerelease':False,'assets':[]}]
class H(http.server.BaseHTTPRequestHandler):
    def log_message(s,*a): pass
    def do_GET(s):
        p=s.path.split('?')[0]; b=json.dumps(rel()).encode() if p=='/releases' else open(d+'/'+p.split('/')[-1],'rb').read()
        s.send_response(200); s.send_header('Content-Type','application/json' if p=='/releases' else 'application/octet-stream'); s.send_header('Content-Length',str(len(b))); s.end_headers(); s.wfile.write(b)
http.server.ThreadingHTTPServer(('127.0.0.1',P),H).serve_forever()

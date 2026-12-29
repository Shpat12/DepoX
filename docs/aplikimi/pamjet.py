# Pret dhe zvogëlon pamjet për dokumentet: pamjet.py PAMJET-E-MANUALIT KUPONET SKICAT DALJA
from PIL import Image, ImageChops, ImageDraw
import os, sys
PAMJET, KUPONET, SKICAT, O = (a.rstrip('/')+'/' for a in sys.argv[1:5]); os.makedirs(O,exist_ok=True)
def sv(i,n,w):
    i=i.convert('RGBA'); bg=Image.new('RGBA',i.size,'white'); bg.alpha_composite(i); i=bg.convert('RGB')
    if i.width>w: i=i.resize((w,round(i.height*w/i.width)),Image.LANCZOS)
    i.quantize(200,method=Image.Quantize.MEDIANCUT,dither=Image.Dither.NONE).save(O+n+'.png',optimize=True)
def rrumb(i):
    m=Image.new('L',i.size,0); ImageDraw.Draw(m).rounded_rectangle((3,3,i.width-4,i.height-4),40,fill=255); o=Image.new('RGB',i.size,'white'); o.paste(i.convert('RGB'),(0,0),m); ImageDraw.Draw(o).rounded_rectangle((3,3,i.width-4,i.height-4),40,outline='#cfd8d3',width=3); return o
def trim(i):
    b=ImageChops.difference(i.convert('RGB'),Image.new('RGB',i.size,'white')).getbbox(); return i.crop((max(0,b[0]-16),max(0,b[1]-16),min(i.width,b[2]+16),min(i.height,b[3]+16)))
full='01-serveri 02-kycja 05-paregjistruar 09-shporta 11-u-pranua 15-offline 16-refuzimi 18-shitjet 23-pa-internet 24-mbylljet 25-punetoret 31-ekrani-i-kycur 32-historia 38-hapja'.split()
for f in os.listdir(PAMJET):
    if not f.startswith('m-'): continue
    n=f[2:-4]; i=Image.open(PAMJET+f)
    if n=='26-punetori': i=i.crop((0,0,i.width,1180))
    if n=='29-fiskal-gati': i=i.crop((0,22,i.width,i.height))
    if n not in full: i=rrumb(i)
    sv(i,n,1700 if n in full else 1040 if i.width<1300 else 1500)
for n in ('sistemi','shitja'): sv(trim(Image.open(SKICAT+n+'.png')),n,1900)
for k in range(1,6): sv(Image.open(KUPONET+f'{k}.png'),f'k{k}',620)
# ana e djathtë e arkës, e zmadhuar
for n in ('11-u-pranua','15-offline','16-refuzimi','05-paregjistruar'):
    i=Image.open(PAMJET+f'm-{n}.png'); sv(i.crop((i.width-796,112,i.width,{'05-paregjistruar':560,'16-refuzimi':830,'11-u-pranua':850}.get(n,790))),n+"-djathtas",796)
print(sum(os.path.getsize(O+f) for f in os.listdir(O))//1024,'KB',len(os.listdir(O)))

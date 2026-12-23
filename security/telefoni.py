"""Kyçja e Super Adminit në prova: lidh telefonin herën e parë dhe jep kodet e tij."""
import base64, hashlib, hmac, struct, time


def code(secret, plus=0, now=None):
    h = hmac.new(base64.b32decode(secret), struct.pack('>Q', int(now or time.time()) // 30 + plus), hashlib.sha1).digest()
    o = h[19] & 15
    return f'{(struct.unpack(">I", h[o:o + 4])[0] & 0x7fffffff) % 1_000_000:06d}'


def secure(post, token, password, now=None):
    """post(rruga, trupi, token) -> json. Kthen çelësin dhe kodet rezervë."""
    secret = post('/auth/two-step/start', {'password': password}, token)['secret']
    return secret, post('/auth/two-step/confirm', {'code': code(secret, 0, now)}, token)['codes']


def admin(post, password='prove-1234', now=None):
    """Në një server të sapokrijuar. Kthen token-in dhe kodet rezervë për kyçjet e tjera."""
    token = post('/auth/login', {'username': 'admin', 'password': password}, None)['token']
    return token, secure(post, token, password, now)[1]

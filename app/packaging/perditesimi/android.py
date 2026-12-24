#!/usr/bin/env python3
"""Prova e përditësimit në emulator: android.py <a.apk> . A e përditëson veten te 9.9.9 dhe versioni i ri kontrollon që të dhënat mbetën.
Dritaret e Android-it preken si nga një njeri."""
import re, subprocess, sys, time

APP = 'com.marketetos.app'


def adb(*a, ok=True):
    r = subprocess.run(['adb', *a], capture_output=True, text=True, timeout=120)
    if ok and r.returncode:
        sys.exit(f"adb {' '.join(a)}: {r.stdout}{r.stderr}")
    return r.stdout


def log():
    return adb('logcat', '-d', '-s', 'flutter:*', 'AndroidRuntime:E', 'PackageManager:*', 'PackageInstaller:*', 'PackageInstallerSession:*')


def wait(text, s=120):
    end = time.time() + s
    while time.time() < end:
        l = log()
        if text in l:
            print('✓', text, flush=True)
            return
        if 'Test failed' in l or 'FATAL EXCEPTION' in l or 'Some tests failed' in l:
            break
        time.sleep(2)
    print(l[-6000:])
    sys.exit(f'Nuk u pa: {text}\n' + adb('exec-out', 'uiautomator', 'dump', '/dev/tty', ok=False)[-3000:])


def press(*names, s=90):
    end = time.time() + s
    while time.time() < end:
        x = adb('exec-out', 'uiautomator', 'dump', '/dev/tty', ok=False)
        for n in names:
            m = re.search(r'text="' + n + r'"[^>]*?class="android\.widget\.Button"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', x, re.I)
            if m:
                a, b, c, d = map(int, m.groups())
                adb('shell', 'input', 'tap', str((a + c) // 2), str((b + d) // 2))
                print('  u prek:', n, flush=True)
                return
        time.sleep(1.5)
    print(x[-4000:], log()[-4000:])
    sys.exit(f'Nuk u gjet butoni {names}')


def version():
    return re.search(r'versionName=(\S+)', adb('shell', 'dumpsys', 'package', APP))[1]


adb('install', '-r', sys.argv[1])
adb('shell', 'appops', 'set', APP, 'REQUEST_INSTALL_PACKAGES', 'allow')
adb('logcat', '-c')
old = version()
adb('shell', 'am', 'start', '-n', APP + '/.MainActivity')
wait('PROVA anulo', 180)
press('Cancel')
wait('PROVA u anulua')
press('Update', 'Install')
wait('PROVA u refuzua')
assert version() == old, version()
press('Update', 'Install')
for _ in range(60):
    if version() == '9.9.9':
        break
    time.sleep(2)
else:
    sys.exit('Versioni mbeti ' + version() + log()[-4000:])
print(f'✓ u përditësua nga {old} te 9.9.9', flush=True)
adb('logcat', '-c')
adb('shell', 'am', 'force-stop', APP)
adb('shell', 'am', 'start', '-n', APP + '/.MainActivity')
wait('PROVA të dhënat mbetën', 120)

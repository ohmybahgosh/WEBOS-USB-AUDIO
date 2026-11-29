"""Screenshots of the TV app from demo.js, at the TV's 1920x1080.
   python3 scripts/screenshots/shoot.py [OUT-FOLDER]
   UA_LANG=ru python3 scripts/screenshots/shoot.py /tmp/ru   (the TV's menu in Russian)"""
import os, sys
from playwright.sync_api import sync_playwright
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
# The assembled app (webos-app/build.sh --no-package), with What's new
SRC = os.path.join(ROOT, 'webos-app', 'dist')
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, 'assets', 'screenshots')
DEMO = open(os.path.join(ROOT, 'scripts', 'screenshots', 'demo.js')).read()
os.makedirs(OUT, exist_ok=True)
# The TV's menu language, which the app follows (UA_LANG=ru or es)
LOCALE = {'ru': 'ru-RU', 'es': 'es-ES'}.get(os.environ.get('UA_LANG', ''), 'en-US')

SHOTS = [
    ('tv-playing', 'playing', []),
    ('tv-on', 'on', []),
    ('tv-off', 'off', []),
    ('tv-plugged', 'plugged', []),
    ('tv-shared', 'shared', []),
    ('tv-flex', 'flex', []),
    ('tv-unavailable', 'unavailable', []),
    ('tv-confirm-on', 'off', ['Enter']),
    ('tv-confirm-off', 'shared', ['Enter']),
    ('tv-where', 'on', ['ArrowDown', 'ArrowDown', 'Enter']),
    ('tv-test', 'playing', ['ArrowRight']),
    ('tv-tested', 'playing', ['ArrowRight', 'Enter']),
    ('tv-more', 'playing', ['ArrowRight', 'ArrowRight']),
    ('tv-help', 'playing', ['ArrowRight', 'ArrowRight', 'ArrowDown', 'Enter']),
    ('tv-update', 'playing&upd=1', []),
    ('tv-update-notes', 'playing&upd=1', ['Enter']),
    ('tv-updating', 'playing&upd=1', ['Enter', 'Enter']),
    ('tv-whatsnew', 'playing&updated=1.0.0', []),
    ('tv-uptodate', 'playing', ['ArrowRight', 'ArrowRight']),
    ('tv-licenses', 'playing', ['ArrowRight', 'ArrowRight', 'ArrowDown', 'ArrowDown', 'ArrowDown', 'Enter']),
    ('tv-module', 'module', []),
]
with sync_playwright() as p:
    b = p.chromium.launch(executable_path=os.environ.get('CHROME') or None)
    errors = []
    for name, tv, keys in SHOTS:
        pg = b.new_page(viewport={'width': 1920, 'height': 1080}, locale=LOCALE)
        pg.on('pageerror', lambda e: errors.append(str(e)))
        pg.add_init_script(DEMO)
        pg.goto('file://' + SRC + '/index.html?tv=' + tv)
        pg.wait_for_timeout(700)
        for k in keys:
            pg.keyboard.press(k)
            pg.wait_for_timeout(250)
        pg.screenshot(path=os.path.join(OUT, name + '.png'))
        pg.close()
    b.close()
if errors:
    print('page errors:', errors); sys.exit(1)
print('ok')

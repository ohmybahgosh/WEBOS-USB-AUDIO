#!/usr/bin/env python3
"""Make the TV app's help QR code, webos-app/src/help-qr.svg.

The app shows it in Help and report, so a phone can open the project's
Discussions.  Run it again if the address changes (HELP_URL in app.js).

    pip install qrcode
    python3 scripts/make-qr.py
"""
import os
import re

import qrcode
import qrcode.image.svg

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(ROOT, 'webos-app', 'src')

url = re.search(r"var HELP_URL = '([^']+)'", open(os.path.join(APP, 'app.js')).read()).group(1)
qr = qrcode.QRCode(border=0, error_correction=qrcode.constants.ERROR_CORRECT_M)
qr.add_data(url)
img = qr.make_image(image_factory=qrcode.image.svg.SvgPathImage)
out = os.path.join(APP, 'help-qr.svg')
img.save(out)
print('Wrote', out, 'for', url)

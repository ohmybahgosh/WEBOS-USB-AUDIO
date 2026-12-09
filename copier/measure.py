#!/usr/bin/env python3
"""Measures uacopy without a TV: test signals in, its output analysed.

    python3 copier/measure.py [path/to/uacopy] [--qemu]

Prints one line per measurement and exits 1 if any is outside its limit.
Needs numpy.  The limits are what the README's Measurements section shows.
"""
import os
import subprocess
import sys
import tempfile

import numpy as np

UACOPY = sys.argv[1] if len(sys.argv) > 1 and not sys.argv[1].startswith('--') else 'uacopy'
QEMU = ['qemu-arm'] if '--qemu' in sys.argv else []
TMP = tempfile.mkdtemp(prefix='uacopy-')
FAILED = []


def run(sig, conf='', in_rate=48000, out_rate=48000, ppm=0, out_format='FLOAT_LE'):
    """sig: float array (n, 2) in -1..1; returns the output as float (m, 2)"""
    src = os.path.join(TMP, 'in.raw')
    dst = os.path.join(TMP, 'out.raw')
    cfg = os.path.join(TMP, 'c.conf')
    with open(cfg, 'w') as f:
        f.write(conf)
    np.clip(np.round(sig * 2147483647.0), -2147483648, 2147483647).astype('<i4').tofile(src)
    subprocess.run(QEMU + [UACOPY, '-i', src, '-o', dst, '--in-format', 'S32_LE', '--out-format', out_format,
                           '--in-rate', str(in_rate), '--out-rate', str(out_rate), '--ppm', str(ppm), '-c', cfg],
                   check=True, stderr=subprocess.DEVNULL)
    if out_format == 'FLOAT_LE':
        y = np.fromfile(dst, '<f4').astype(np.float64)
    elif out_format == 'S16_LE':
        y = np.fromfile(dst, '<i2') / 32768.0
    else:
        y = (np.fromfile(dst, '<i4') >> 8) / 8388608.0
    return y.reshape(-1, 2)


def sine(f, db, secs=3.0, rate=48000):
    t = np.arange(int(secs * rate)) / rate
    x = 10 ** (db / 20) * np.sin(2 * np.pi * f * t)
    return np.stack([x, x], axis=1)


def middle(y, rate):
    """the steady part: skip the first and last half second"""
    return y[rate // 2:-rate // 2, 0]


def thdn_db(y, f, rate):
    """THD+N: everything that isn't the tone, 20 Hz to 20 kHz, against the tone"""
    n = len(y)
    w = np.kaiser(n, 38)
    spec = np.abs(np.fft.rfft(y * w)) ** 2
    freqs = np.fft.rfftfreq(n, 1 / rate)
    band = (freqs >= 20) & (freqs <= 20000)
    tone = np.abs(freqs - f) < 25
    total = spec[band].sum()
    sig = spec[band & tone].sum()
    return 10 * np.log10((total - sig) / sig)


def rms_db(y):
    return 20 * np.log10(np.sqrt(np.mean(y ** 2)) + 1e-30)


def check(name, value, limit, unit='dB', higher_is_worse=True):
    ok = value <= limit if higher_is_worse else value >= limit
    print(f"{'ok  ' if ok else 'FAIL'} {name}: {value:.2f} {unit} (limit {'<=' if higher_is_worse else '>='} {limit} {unit})")
    if not ok:
        FAILED.append(name)


def response_db(f, conf='', in_rate=48000, out_rate=48000, ppm=0):
    y = middle(run(sine(f, -20, 1.5, in_rate), conf, in_rate, out_rate, ppm), out_rate)
    return rms_db(y) - rms_db(sine(f, -20, 1.0)[:, 0])


def main():
    # 1. A 1 kHz tone, straight through at 48 kHz (no drift)
    y = middle(run(sine(997, -1)), 48000)
    check('THD+N, 997 Hz at -1 dBFS, 48 kHz, 32-bit float out', thdn_db(y, 997, 48000), -120)

    # 2. The same while it corrects a 500 ppm clock difference
    y = middle(run(sine(997, -1), ppm=500), 48000)
    check('THD+N, 997 Hz, correcting 500 ppm of drift', thdn_db(y, 997 * 1.0005, 48000), -110)

    # 3. A device that only plays 44.1 kHz
    y = middle(run(sine(997, -1), out_rate=44100), 44100)
    check('THD+N, 997 Hz, 48 kHz to 44.1 kHz', thdn_db(y, 997, 44100), -110)

    # 4. 16-bit device: TPDF dither keeps the error noise, not distortion
    y = middle(run(sine(997, -1), out_format='S16_LE'), 48000)
    check('THD+N, 997 Hz into a 16-bit device (dithered)', thdn_db(y, 997, 48000), -88)
    y = middle(run(sine(997, -100), out_format='S16_LE'), 48000)
    spec = np.abs(np.fft.rfft(y * np.kaiser(len(y), 38)))
    freqs = np.fft.rfftfreq(len(y), 1 / 48000)
    harm = spec[np.abs(freqs - 2991) < 5].max() / spec[np.abs(freqs - 997) < 5].max()
    check('a -100 dBFS tone on 16 bits: 3rd harmonic below the tone', 20 * np.log10(harm + 1e-30), -20)

    # 5. Frequency response, flat, 20 Hz to 20 kHz
    worst = max(abs(response_db(f)) for f in (20, 50, 100, 1000, 5000, 10000, 15000, 18000, 20000))
    check('frequency response 20 Hz to 20 kHz, 48 kHz', worst, 0.05)
    worst = max(abs(response_db(f, out_rate=44100)) for f in (20, 1000, 10000, 18000, 20000))
    check('frequency response 20 Hz to 20 kHz, to 44.1 kHz', worst, 0.1)

    # 6. Silence in, the noise floor out (32-bit float, no dither)
    y = middle(run(np.zeros((48000 * 2, 2)), 'dither=off'), 48000)
    check('noise floor with silence in', rms_db(y) if np.any(y) else -300, -140)

    # 7. Boost: +12 dB on a -1 dBFS tone never goes past -1 dBFS
    y = run(sine(997, -1), 'boost=12\n')
    check('peak with +12 dB boost on a -1 dBFS tone', 20 * np.log10(np.abs(y).max()), -0.99)

    # 8. Presets do what they say
    check('bass preset at 50 Hz vs 1 kHz', response_db(50, 'eq=bass\n') - response_db(1000, 'eq=bass\n'), 4.5, higher_is_worse=False)
    check('voice preset at 2.5 kHz vs 100 Hz', response_db(2500, 'eq=voice\n') - response_db(100, 'eq=voice\n'), 6, higher_is_worse=False)
    flat = abs(response_db(1000, 'eq=flat\n'))
    check('flat preset at 1 kHz', flat, 0.01)

    # 9. Mono and swap
    t = np.arange(48000) / 48000
    st = np.stack([np.sin(2 * np.pi * 440 * t), np.zeros_like(t)], axis=1) * 0.5
    y = run(st, 'channels=swap\n')[12000:36000]
    check('swap: left now silent', rms_db(y[:, 0]), -100)
    y = run(st, 'channels=mono\n')[12000:36000]
    check('mono: both sides equal', abs(rms_db(y[:, 0]) - rms_db(y[:, 1])), 0.01)

    print(f"\n{'all ok' if not FAILED else 'failed: ' + ', '.join(FAILED)}")
    return 1 if FAILED else 0


if __name__ == '__main__':
    sys.exit(main())

# The copier (`uacopy`)

The program that plays Speakers + USB: it reads the TV's sound feed and plays it on the USB device.  The script (`usb-audio.sh`) starts and stops it, and writes its settings.  See the main README's [Speakers + USB](../README.md#speakers--usb) for what it does, and SECURITY.md for what it's allowed to do.

- `uacopy.c`: the whole program.  The feed is read at 32 bits where offered, the processing is 64-bit floating point (channels, balance, equalizer, boost with a look-ahead limiter, night mode compressor, software volume), the two clocks are kept in step by a Kaiser-windowed sinc resampler (100 taps, 1024 phases) whose ratio a PI controller moves by a few parts per million, and TPDF dither takes it to the device's bit depth.
- `tinyalsa/`: [tinyalsa](https://github.com/tinyalsa/tinyalsa) at 0310596, BSD-3-Clause (see `tinyalsa/NOTICE`), without its plugin loader.  Two local changes: `pcm_get_xruns()` at the end of `src/pcm.c`, and `src/compat.c`.
- `build.sh`: `sh copier/build.sh` builds `bin/uacopy-armv7`, the TV's (static, 32-bit ARM, which every webOS TV runs).  `sh copier/build.sh native` builds one for this computer.
- `bin/uacopy-armv7`: the committed build that goes into the app.  CI rebuilds it with Ubuntu 24.04's `gcc-arm-linux-gnueabihf` and checks it's the same file, byte for byte.
- `measure.py`: test signals through the copier's file mode, checked against limits.  `python3 copier/measure.py copier/bin/uacopy`, or the ARM build with `copier/bin/uacopy-armv7 --qemu`.

Without a TV, the file mode runs the same processing on raw files:

```sh
copier/bin/uacopy -i in.raw -o out.raw --in-format S32_LE --out-format S16_LE \
    --in-rate 48000 --out-rate 44100 --ppm 120 -c settings.conf
```

Settings files are `name=value` lines: `vol` (dB or `mute`), `boost`, `balance`, `channels`, `eq`, `bands`, `eqfile`, `night`, `dither`.  The comment at the top of `uacopy.c` lists them.

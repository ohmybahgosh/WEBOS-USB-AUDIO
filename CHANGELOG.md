# Changelog

Every change that matters to someone using USB Audio, newest first.  The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).  The same changes in other languages: [Русский](docs/changelog.ru.md), [Español](docs/changelog.es.md).

## [1.1.0] - 2026-12-09

### Added

- **Speakers + USB.**  A second way to get sound to a USB device: the TV keeps playing through its own Sound Out, and a copy of the TV's sound goes to the USB device.  It's what USB Audio uses on TVs without LG's USB output (webOS 4 to 6), and you can pick it on any TV under **Output**.  The app has **USB volume** and **Audio delay** rows (◀ ▶ on the remote), and **Find the TV's sound**, which listens to each of the TV's sound feeds while something plays.  The volume is kept for each USB device and starts at 30%.  It plays with `alsaloop`, which keeps the TV's and the device's clocks in step, or `arecord` and `aplay` where `alsaloop` won't run, and it only ever stops processes it started.  Built on the copy approach of webos-usb-dac-audio and the `hw:0,13` feed webos-audiostream-remote documented.  Not tried on a TV yet: a report helps.
- **Speakers + USB controls.**  **Follow the TV volume**: the remote's volume and mute move the USB volume too, a set number of dB for each step (**Follow step**, 2 dB unless changed), from where it was set.  The **Audio delay** and channels are kept for each USB device, the copy fades in instead of starting loud, and if it keeps breaking up, USB Audio raises the delay by itself and says so.
- **The copier.**  Speakers + USB is played by USB Audio's own copier (`uacopy`, source in `copier/`): 32 bits from the TV where it offers them, 64-bit processing, the TV's and the device's clocks kept in step by a high quality resampler instead of dropped or repeated samples, and dither down to the device's bit depth.  Measured at -157 dB of distortion and noise straight through, -125 dB while matching clocks 500 ppm apart, and flat to ±0.01 dB from 20 Hz to 20 kHz (`copier/measure.py`, which CI runs).  `alsaloop` stays as the fallback.
- **The Tune tab.**  For Speakers + USB, kept for each USB device: an **Equalizer** (Flat, Bass, Treble, Clear voice, Cinema, Music, Loudness, or five bands of your own, or an AutoEQ headphone profile with `set eqfile`), **Boost** up to +12 dB with a limiter that never clips, **Balance**, **Night mode**, **Channels**, **Follow step**, **Volume limit**, and **Sound quality**, which shows the formats, the clock matching and any dropouts while it plays.  Settings change while it plays, with no gap.
- **Feeds checked for speed.**  Some of the TV's sound feeds only run while LG itself uses them, and give a trickle that plays far too slow.  Find the TV's sound skips them, and the copy moves to the next feed by itself if one slows down.  `measure` shows each feed's format, speed and real bit depth.
- **No loud surprise when the sound leaves USB.**  LG brings the other output back at the volume it last had there.  USB Audio now mutes first, switches, lowers the TV's volume to 10 if it was higher (`set safevol`), and unmutes.

## [1.0.4] - 2026-12-01

### Added

- **webOS 26.**  LG moved the switch on webOS 26: the sound daemon there reads it from systemprofile, not configd, so 1.0.3 couldn't turn it on (thanks to exkc for pointing this out).  On webOS 26, USB Audio now copies systemprofile's folder into RAM, adds one override file to the copy, and mounts the copy over the folder.  LG's own files never change, turning it off unmounts the copy, and a restart without the app is a stock TV.  It picks the method by what the TV's sound daemon reads, so webOS 22 to 25 keep the configd method.  Tested against the C2's webOS 26 firmware, and the override itself on a webOS 25 TV, but not yet on a TV running webOS 26: a report from one would help.

### Fixed

- **About no longer cut off.**  The More tab now scrolls with the focus when its rows don't all fit, so the last row shows whole.

## [1.0.3] - 2026-12-01

### Added

- **Credit to exkc.**  About USB Audio now thanks exkc, whose hackprofiles found LG's USB audio lock first, by a different route.

## [1.0.2] - 2026-11-29

### Added

- **Reports from your phone.**  Help and report has two QR codes, a TV report and a bug report.  Scan one and GitHub's form opens on your phone with this TV's model, versions, USB device and report already filled in.  Nothing is sent until you post it.

## [1.0.1] - 2026-11-29

### Fixed

- **Results no longer split words.**  In the app's result box, a long line now wraps between words, so "USB Device" no longer breaks across two lines.

## [1.0.0] - 2026-11-29

### Added

- **Turns on LG's hidden USB sound output.**  USB headsets, USB speakers and USB DACs play the TV's sound, from LG's own Settings > Sound > Sound Out > Use Wired Speaker > USB Device, with LG's automatic switching, volume buttons and lip sync.
- **Nothing installed or replaced.**  It adds one name to LG's list of features through LG's own settings service, at every start, and leaves no saved copy behind, so a start without it is a stock TV.
- **Puts the sound back first.**  Turning it off moves the sound to the output you had before, so nothing goes quiet.
- **Your output comes back after an unplug.**  LG sometimes picks plain TV Speaker when the USB device is unplugged.  USB Audio puts back the output you had, HDMI(ARC) soundbar included, within the second.
- **Test sound.**  A 3 second tone, both sides, left only or right only.
- **Works alongside TiviBro**, which can turn on the same switch: neither turns it off while the other still uses it.
- **Updates itself** from signed releases, with what's new before and after.
- **In English, Español and Русский.**  The app follows the TV's menu language, or the one you pick in More > Language.
- **Help on your phone.**  Help and report makes a short report and shows a QR code to the project's GitHub Discussions.

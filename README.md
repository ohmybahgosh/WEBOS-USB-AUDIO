<div align="center">

# WEBOS-USB-AUDIO

**USB headsets, speakers and DACs on your rooted LG TV, through LG's own hidden sound output.**

[![CI](https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/actions/workflows/ci.yml/badge.svg)](https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/ohmybahgosh/WEBOS-USB-AUDIO?color=a78bfa)](https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/releases/latest)
[![webOS](https://img.shields.io/badge/webOS-22%20to%2026-a78bfa)](#which-tvs)
[![Homebrew Channel](https://img.shields.io/badge/Homebrew%20Channel-ohmybahgosh.dev%2Frepo-a78bfa)](#install)
[![Signed releases](https://img.shields.io/badge/releases-signed-3ef08f)](SECURITY.md#signed-releases)
[![POSIX sh](https://img.shields.io/badge/POSIX-sh-89e051)](usb-audio.sh)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

<img src="assets/screenshots/tv-playing.png" width="100%" alt="USB Audio on a TV: Sound goes to USB.  Sound Out is USB Device, the USB Audio Device plugged in at 48 kHz stereo, turned on at every start.  On the right, the Sound tab with the USB sound switch on." />

**[Install](#install)** · **[Where it shows up](#where-it-shows-up)** · **[What works](#what-works)** · **[Which TVs](#which-tvs)** · **[FAQ](#faq)**

</div>

LG built a complete USB sound output into webOS: plug in a USB headset, USB speaker or USB DAC, and the TV plays through it, with its own entry in LG's Sound Out menu, automatic switching, volume buttons and lip sync.  Then LG switched it off on every TV except the 42" OLED Flex.

**USB Audio** switches it back on.  It's one switch in a TV app you run with the remote, through the [Homebrew Channel](https://github.com/webosbrew/webos-homebrew-channel), with the same script underneath for SSH.  Stock Native LG uses LG's own output and menu without installing drivers or replacing LG files.

> [!NOTE]
> **Credit where it's due: exkc got there first.**  [exkc](https://git.exkc.moe/qvh)'s [hackprofiles](https://git.exkc.moe/qvh/moe.exkc.hackprofiles) (first commit Nov 19, 2026) found and published LG's USB audio lock before USB Audio existed.  We didn't know about it while building USB Audio and found the lock on our own, through configd's `usbSoundOutput`, the flag LG's sound daemon reads on webOS 22 to 25.  exkc's route goes through LG's newer `com.webos.service.systemprofile` service: it sits in front of it and reports `audioRenderer.enableUsbSoundOutput` as on, for LG services patched to ask it.  exkc also pointed out that webOS 26 reads the switch from systemprofile, which our first firmware survey missed, and that led to USB Audio's webOS 26 support in 1.0.4 (its own method, no code from hackprofiles).  exkc also made [QwQHome](https://git.exkc.moe/qvh/moe.exkc.hoooooooooom), the launcher OpenLauncher is built on.  Thank you, exkc!

> [!TIP]
> **Not a copy of the sound, by default.**  A couple of good webOS projects get audio out by copying it as it plays: [webos-usb-dac-audio](https://github.com/Quadry92/webos-usb-dac-audio) pipes the TV's sound to a USB DAC, and [webos-audiostream-remote](https://github.com/nickvsnetworking/webos-audiostream-remote) streams it over Wi-Fi.  USB Audio's default works differently: it turns on the output LG already built, so the TV sends its sound to USB itself, with LG's menu, the remote's volume and lip sync.  Where LG's output isn't there (webOS 4 to 6), or when you want the TV speakers playing too, USB Audio can copy the sound instead: that's [Speakers + USB](#speakers--usb), new in 1.1.0.

> [!NOTE]
> **Why not just one `setConfigs` call?**  The quickest way to turn this on is one call that adds `usbSoundOutput` to `profile.list` with `com.webos.service.config/setConfigs`.  It works, and configd keeps it across restarts.  That's the problem:
>
> - **It stays after you uninstall.**  configd saves it in `/var/preferences/configd_factory_db.json`.  Remove the app, or lose root to a firmware update, and nothing is left to undo it.
> - **It saves LG's whole list, not one flag.**  `profile.list` is a single value, so the saved copy freezes every name in it.  If a later firmware changes LG's list, the old copy quietly hides LG's changes.
> - **Undoing it isn't clean either.**  Setting it back to `null` still leaves a trace in configd's saved file (tested on a C2).
>
> **What USB Audio does instead:** a startup hook adds the name in memory at each start, and the app takes its own entry back out of configd's saved file (with a backup), because configd writes its whole list to disk whenever any app saves a setting.  After the app is removed, the stock Native LG claim clears at the next start.  The watcher is separate: it puts your soundbar back when you unplug, since LG drops it.
>
> **Why not configd's `volatile` option?**  It keeps a value in memory only, and it works on LG's build (tested on a C2).  But it's the weakest layer: any app that saves `profile.list` normally overrides it, and configd can wipe it while the TV is running, which would switch USB sound off without warning.  We chose a switch that stays on until you turn it off.
>
> **The one edge case:** if another app saves a configd setting and root is lost before the next restart, the flag can stay saved.  If that ever happens, `sh usb-audio.sh off` or a factory reset clears it.
>
> **On webOS 26** the stock Native LG switch uses a RAM copy of systemprofile's folder with its override added.  The original folder stays untouched.  See [Which TVs](#which-tvs).

> [!IMPORTANT]
> **What you get with stock Native LG:**
>
> | Feature | What it does |
> |---|---|
> | **USB Device** in LG's menu | Settings > Sound > Sound Out > Use Wired Speaker > **USB Device**, with LG's own help text |
> | Switches by itself | Plug a device in and the TV's sound goes to it.  Unplug it and the sound goes back to what you had before, soundbar included |
> | Every app and input | YouTube, Netflix, live TV, HDMI inputs: the TV decodes everything, then sends it over USB |
> | Volume and lip sync | The remote's volume works, a headset's own volume and mute buttons work, and LG keeps the picture and sound in sync |
> | Undo in one press | Turn it off and the sound goes back to your previous output first, then the TV is back to stock |

> [!NOTE]
> **Tested on two TVs.**  The maintainer tested an LG C2 on webOS 25.  The contributor tested Native LG and experimental ALSA compatibility on an LG C3 on webOS 26.  See [Which TVs](#which-tvs).  If you try it, a [TV report](https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/issues/new?template=tv-report.yml) helps, whether it worked or not.

<details>
<summary><b>How this is built: AI-assisted, tested on a real TV</b></summary>

<br>

I, [OhMyBahGosh](https://github.com/ohmybahgosh), build USB Audio with AI coding agents (Claude), directed, reviewed and tested by me.  AI writes a lot of the code here; I decide what it does, check how it does it, and nothing ships until it's run on a real TV (an LG C2 on webOS 25).

The findings that shaped it came from LG's own firmware and that real-TV testing: the gate in LG's sound daemon, the OLED Flex being the only TV LG turns it on for, LG's settings service saving the change forever unless it's cleaned up, `luna-send` quietly eating the script's input, and LG picking plain TV Speaker after an unplug instead of the soundbar you had.  [How we checked](docs/firmware-audit.md) has the firmware survey, and the [changelog](CHANGELOG.md) has the rest.

- **Tests on every push:** the script runs against a fake TV (its own settings service, sound settings, sound cards and saved settings file) under busybox `sh` (the TV's shell), dash and bash, along with ShellCheck, the release signing checks and a build of the TV app.
- **Signed releases:** an update only installs if its release is signed with the project's key ([SECURITY.md](SECURITY.md#signed-releases)).  The Homebrew Channel checks the download's SHA-256 too.
- **Stock Native LG:** the switch applies live without restarting the audio services.  Off restores the stock switch.

Commits list me as the author and Claude as the committer, which is why they show as Verified.  Found a problem?  See [SECURITY.md](SECURITY.md) or open an issue.

</details>

## Standout features

- **LG's own output, not a workaround.**  No capture-and-replay, no driver, no extra player.  The TV treats a USB device like its optical or HDMI(ARC) output, in its own menu.  [Where it shows up](#where-it-shows-up)
- **Speakers + USB, for every webOS.**  New in 1.1.0: on TVs without LG's output (webOS 4 to 6), or to keep the TV speakers playing, USB Audio sends a copy of the TV's sound to the USB device, with its own volume and delay in the app.  [Speakers + USB](#speakers--usb)
- **Native LG at startup.**  With stock Native LG, **USB sound** turns it on now and at every start.  Plug a device in and LG switches to it.  [The TV app](#the-tv-app)
- **Your soundbar comes back.**  After an unplug, LG sometimes picks plain TV Speaker.  USB Audio notices within the second and puts back the output you had, HDMI(ARC) soundbar included.
- **The stock Native LG switch lives in memory.**  The startup hook reapplies it, and Off clears USB Audio's claim.  [Is it safe?](#is-it-safe)
- **Test sound, left and right.**  A 3 second tone through both sides, the left only or the right only, so you know the device works and isn't swapped.
- **Plays well with TiviBro.**  [TiviBro](https://github.com/ohmybahgosh/TiviBro) is getting the same switch, and neither app turns it off while the other still uses it.  [With TiviBro](#with-tivibro)
- **Signed updates from the app.**  **Updates** installs a new version through the Homebrew Channel, but only a release signed with the project's key.  [Updates](#updates)

## Contents

- [Install](#install)
- [Where it shows up](#where-it-shows-up)
- [What works](#what-works)
- [Speakers + USB](#speakers--usb)
- [The TV app](#the-tv-app): [updates](#updates)
- [Which TVs](#which-tvs)
- [With TiviBro](#with-tivibro)
- [Is it safe?](#is-it-safe)
- [Turning it off and uninstalling](#turning-it-off-and-uninstalling)
- [Over SSH](#over-ssh)
- [FAQ](#faq) and [troubleshooting](#troubleshooting)
- [Development](#development), [help and contributing](#help-and-contributing), [thanks](#thanks), [license](#license)

There's also a [wiki](https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/wiki) with step-by-step pages.

## Install

You need a rooted LG webOS TV with the [Homebrew Channel](https://github.com/webosbrew/webos-homebrew-channel) ([RootMyTV](https://rootmy.tv), [faultmanager-autoroot](https://github.com/throwaway96/faultmanager-autoroot), [SlopBro](https://github.com/throwaway96/slopbro), DejaVuln and the rest).  Not rooted yet?  Check your firmware at [CanI.RootMy.TV](https://cani.rootmy.tv/).  On webOS 26, use the Homebrew Channel 0.8.0 or later.

**From the Homebrew Channel (easiest):**

1. Open the Homebrew Channel, then **Settings**, then **Add repository**, and enter `https://ohmybahgosh.dev/repo`.
2. Back in the app list, install **USB Audio**.
3. Open it and turn on **USB sound**.  Then plug in your USB headset, speaker or DAC.

**Or install the IPK yourself:** download `org.ohmybahgosh.usbaudio_*_all.ipk` from the [latest release](https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/releases/latest) and install it with [webOS Dev Manager](https://github.com/webosbrew/dev-manager-desktop) or `ares-install`.  Every release file is signed ([how to check](SECURITY.md#signed-releases)).

**Over SSH, without the app:**

```sh
wget -O /tmp/usb-audio.sh https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/releases/latest/download/usb-audio.sh
wget -O /tmp/ua.js https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/releases/latest/download/ua.js
sh /tmp/usb-audio.sh check   # would it work on this TV?  (changes nothing)
sh /tmp/usb-audio.sh on      # turn on now and at every start
```

> [!TIP]
> **Plugged the device in before turning USB sound on?**  LG shows **USB Device** greyed out until the device is plugged in again.  Unplug it and plug it back in, or choose **Use the USB device now** in the app.

## Where it shows up

Once USB sound is on, LG's own menu has it: **Settings > Sound > Sound Out > Use Wired Speaker > USB Device**, next to Optical Out Device and HDMI(ARC) Device.  LG's help text there reads: "Enjoy TV sound through USB headset and USB speaker.  It may not work properly depending on the connected device because of compatibility issues."

<p><img src="assets/screenshots/lg-menu.png" width="34%" alt="LG's Use Wired Speaker menu on a C2: Optical Out Device, HDMI(ARC) Device, and USB Device, selected"> <img src="assets/screenshots/tv-where.png" width="64%" alt="USB Audio's Where to find it: Settings, Sound, Sound Out, Use Wired Speaker, USB Device, with LG's help text and how switching works"></p>

From then on it's LG's feature, working the way LG made it:

- **Plug a device in:** the TV's sound goes to it, and LG shows "Sound Out Settings will be changed automatically."
- **Unplug it:** the sound goes back to what you had before.  LG sometimes picks plain TV Speaker instead of your soundbar; USB Audio puts your output back within the second.
- **Pick it by hand** in LG's menu or Quick Settings, like any other output.

## What works

| Area | What works |
|---|---|
| **Devices** | USB headsets, USB speakers, USB sound cards and USB DACs that work on a computer without a driver (USB Audio Class).  Most do |
| **Sound** | Every app and input.  The TV decodes Dolby Digital, Dolby Digital Plus, AAC, MP3, Opus, FLAC and the rest, then sends plain PCM over USB |
| **Format** | 48 kHz stereo on the tested headset.  A stereo device gets the TV's mix folded to stereo |
| **Volume** | The remote's volume, and a headset's own volume and mute buttons (the TV sees them as a remote too) |
| **Lip sync** | LG's own, as on its other outputs |
| **Not on this output** | Sound Mode and the equalizer (LG shows "Not Supported", the same as on the OLED Flex), Dolby passthrough, and the headset's microphone |

Not tried yet: whether a multichannel USB sound card gets the TV's surround mix, and whether a 96 or 192 kHz DAC gets more than 48 kHz.  If you have one, a [TV report](https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/issues/new?template=tv-report.yml) would answer it.

## Speakers + USB

**New in 1.1.0.**  Tried on an LG C2 (webOS 25) with a USB headset, played alongside the TV speakers, a soundbar, and both at once (WOW Orchestra), in sync.  The copier described below is measured on a computer and in an ARM emulator, and isn't on a TV yet.  A [TV report](https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/issues/new?template=tv-report.yml) helps a lot here.

LG's USB output (the default) makes the USB device the TV's Sound Out, so the speakers go quiet.  **Speakers + USB** is the other way: the TV keeps playing through its own Sound Out (speakers, a soundbar, optical, or LG's WOW Orchestra), and a copy of the TV's sound goes to the USB device as well.  It's what USB Audio uses on TVs that don't have LG's output (webOS 4 to 6, 2018 to 2021), and it can be picked on any TV under **Output**.

| | LG's USB output | Speakers + USB |
|---|---|---|
| **TV speakers, soundbar** | Quiet while the USB device plays | Keep playing, or quiet with **USB only** |
| **Volume** | The remote | **USB volume** in the app (◀ ▶), kept for each device, or **Follow the TV volume** so the remote sets it too |
| **Lip sync** | LG's own | **Audio delay** in the app (◀ ▶), 20 to 1000 ms, kept for each device |
| **Equalizer** | LG's menu shows "Not Supported" | Presets, five bands of its own, or an AutoEQ headphone profile, kept for each device |
| **Works on** | webOS 22 and newer | webOS 4 and newer, where the TV shows a sound feed |
| **LG's menu** | USB Device under Sound Out | Not in LG's menu: Sound Out stays what was picked |

### How it works

It reads the TV's sound mix from one of the TV's own capture devices (the "feed") and plays it on the USB device.  A feed has to carry sound at full speed: some run only while LG itself uses them, and give a trickle that would play far too slow.  USB Audio checks both, and moves on to the next feed by itself if one slows down.  With something playing, **Find the TV's sound** listens to each feed for 2 seconds and keeps the one with sound.  It waits for a USB device and starts by itself when one is plugged in, and only ever stops the processes it started.

The copy is played by USB Audio's own copier (`uacopy`, source in [copier/](copier/)), a small program that talks to the sound devices directly:

- **32 bits in, 64-bit processing.**  It reads the feed at 32 bits where the TV offers them, and everything after that runs in 64-bit floating point.
- **No dropped or repeated samples.**  The TV and the USB device each have their own clock, and they never run at exactly the same speed.  The copier keeps them in step with a high quality resampler whose ratio moves a few parts per million, rather than skipping or doubling samples, which clicks.  A device that can't play 48 kHz gets the same resampler at the right ratio.
- **Dither** down to the device's own bit depth, so quiet passages fade out smoothly on a 16-bit device instead of turning grainy.
- **Live settings.**  Equalizer, boost, balance, channels and night mode change while it plays, with no restart or gap.

Where the copier can't open a device, USB Audio falls back to `alsaloop` (in every LG firmware from webOS 3.9 to 26), and then to `arecord` piped into `aplay`.

### Measurements

From `python3 copier/measure.py`, which CI runs on every change, both on a computer and on the TV's ARM build in an emulator:

| | |
|---|---|
| Distortion and noise (THD+N), 1 kHz at -1 dBFS, 48 kHz | -157 dB |
| The same while matching clocks 500 ppm apart | -125 dB |
| The same, 48 kHz to a 44.1 kHz device | -118 dB |
| Into a 16-bit device, dithered | -93 dB (16-bit's own limit) |
| Frequency response, 20 Hz to 20 kHz | ±0.01 dB |
| Peak with +12 dB of boost on a -1 dBFS tone | -1.0 dBFS, no clipping |

`sh usb-audio.sh measure` shows what each of the TV's feeds really carries: format, speed, whether there's more than 16 bits in it, and level.

### The controls

On the **Sound** tab:

- **USB volume.**  Set with ◀ ▶ and kept for each USB device, starting at 30%.  On a device with its own volume control, USB Audio sets that.  On one without (many DACs and some headsets), the copier's own volume does it.
- **USB only.**  For the USB device alone: while it's plugged in, the TV's speakers or soundbar go quiet and the copy keeps playing.  On webOS 26, Sound Out goes to headphone output (LG has it there even without a jack), so the remote's volume and LG's volume bar keep working and the USB device follows them (thanks to akc231 for finding it).  On older TVs, or when a soundbar on HDMI(ARC) takes Sound Out back, the TV's volume goes to 0 instead: the copy is taken before it, so the USB device keeps its own level, and volume up on the remote brings the speakers back any time.  (Not mute: LG keeps the mute icon on screen.)  Everything goes back when the device is unplugged or USB only is turned off.
- **Follow the TV volume.**  On: the remote's volume buttons move the USB volume too, from where it was set, and mute mutes it.  Each step of the TV's volume is 2 dB by default (**Follow step** on the Tune tab, 1 to 6 dB), never above the volume limit.
- **Audio delay.**  Set with ◀ ▶ and kept for each USB device, since a USB headset and a USB DAC lag differently.  If the copy keeps breaking up, USB Audio adds 40 ms by itself (up to 400 ms), restarts it, and the app says so.

On the **Tune** tab, kept for each USB device:

- **Equalizer.**  ◀ ▶ picks a preset: Flat, Bass, Treble, Clear voice, Cinema, Music or Loudness.  OK opens five bands of its own (60 Hz to 12 kHz, ±12 dB).  Over SSH, `set eqfile` takes an [AutoEQ](https://github.com/jaakkopasanen/AutoEq) `ParametricEQ.txt`, which corrects a known pair of headphones.  Boosts in a curve are kept under full scale automatically.
- **Boost.**  Up to +12 dB for quiet devices.  A look-ahead limiter holds peaks at -1 dBFS, so it never clips.
- **Balance.**  Moves the sound left or right.
- **Night mode.**  A gentle compressor: quiet parts up, loud parts down.
- **Channels.**  Stereo, left and right swapped, or mono (for one ear, or a single speaker).
- **Volume limit.**  The USB volume never goes past it.
- **Sound quality.**  While the copier plays: the formats on both sides, how far apart the clocks are, the loudest peaks, whether the limiter worked, and any dropouts.

The copy fades in from silence instead of starting loud.

### Coming back from USB

When the sound leaves the USB device (turning USB sound off, switching to Speakers + USB, or unplugging), LG brings the other output back at the volume it last had there, which can be loud.  USB Audio mutes first, switches, lowers the TV's volume to 10 if it was higher (`set safevol`, 0 to 100), then unmutes.

Turning it off and uninstalling work the same as with LG's output: the copy stops, and a start without USB Audio is a stock TV.  On a TV in Speakers + USB, LG's settings are never touched.

The copy idea isn't new: [webos-usb-dac-audio](https://github.com/Quadry92/webos-usb-dac-audio) does it with a pasted script, and [webos-audiostream-remote](https://github.com/nickvsnetworking/webos-audiostream-remote) documented the `hw:0,13` feed.

## The TV app

Three tabs, sized for a big screen and the remote:

- **Sound:** **USB sound** (the switch), **Use the USB device now** (when one is plugged in but isn't the output), **Where to find it** and **What works**.
- **Test:** **Test sound**, **Left only**, **Right only** and **Device details** (the name, formats, rates and channels the TV sees).
- **More:** **Updates**, **Help and report** (a short report, and two QR codes that open a TV report or a bug report on your phone with this TV's details filled in), **Language**, **Licenses** and **About**.

The left side always shows where the TV's sound goes, the USB device plugged in, whether it's on at every start, and who turned it on.

<p><img src="assets/screenshots/tv-on.png" width="49%" alt="USB sound is on, nothing plugged in yet: plug in a USB headset, speaker or DAC and the TV switches to it by itself"> <img src="assets/screenshots/tv-plugged.png" width="49%" alt="A device plugged in that isn't the output yet: Use the USB device now, and the tip for a device greyed out in LG's menu"></p>

<p><img src="assets/screenshots/tv-confirm-on.png" width="49%" alt="Turn USB sound on?  The stock Native LG confirmation explains what changes and how to undo it"> <img src="assets/screenshots/tv-off.png" width="49%" alt="USB sound is off: this TV has LG's USB sound output, switched off"></p>

<p><img src="assets/screenshots/tv-test.png" width="49%" alt="The Test tab: Test sound, Left only, Right only, Device details"> <img src="assets/screenshots/tv-tested.png" width="49%" alt="Did you hear it?  A 3 second tone played through USB Device"></p>

<p><img src="assets/screenshots/tv-more.png" width="49%" alt="The More tab: Updates (up to date), Help and report, Language, Licenses, About"> <img src="assets/screenshots/tv-help.png" width="49%" alt="Help and report: the start of the report, with the TV's model, versions and the USB device, and QR codes for a TV report and a bug report"></p>

### Updates

Each time it opens, the app asks GitHub for a newer release, and **Updates** in the More tab says whether there is one.  When there is, an **Update to v…** row appears at the top of the More tab and the tab gets a dot.  Choose it to see what's new, then OK: the Homebrew Channel downloads and installs it, and the app opens again by itself to show what changed.  Stock Native LG can stay on during the update.  Turn off experimental ALSA compatibility before installing.

Only a release signed with the project's release key (or its backup key) is accepted, only from this project's own release address, and the Homebrew Channel checks the download's SHA-256 before it installs.  That check is the only network request USB Audio makes, and only when the app is open.

<p><img src="assets/screenshots/tv-update.png" width="49%" alt="A newer release: Update to v1.1.0 at the top of the More tab"> <img src="assets/screenshots/tv-whatsnew.png" width="49%" alt="Updated to v1.0.0: what's new, shown once after an update"></p>

## Which TVs

USB Audio checks before it changes anything.  LG's USB output only turns on where all four parts are there: LG's sound daemon knows the USB output, its config has the `usb_speaker` output, the kernel has a USB audio driver (built in, or LG's own module, which it loads), and LG's settings service answers.  Speakers + USB needs `aplay` and `arecord`, a USB audio driver, and a sound feed of the TV's own.  Where neither way works, the app says **Not available on this TV** and why, and changes nothing.

We read LG's own firmware to see which TVs have the output:

| Status | webOS | TVs | Why |
|---|---|---|---|
| **Tested by the maintainer** | webOS 25 | 2022 C2 (OLED65C2PUA), firmware 33.31.68 | Native LG works |
| **Tested by the contributor** | webOS 26 | 2023 C3 (OLED65C3PUA), firmware 43.21.96 | Native LG and experimental ALSA compatibility tested |
| **Should work** | webOS 22, 23, 24 and 25 | 2022 and newer, OLED and LCD | Every firmware we read has the output, the gate and the driver |
| **Firmware evidence** | webOS 26 | Other OLED and LCD models | The stock Native LG switch uses systemprofile.  ALSA compatibility is limited to reviewed configurations |
| **Speakers + USB, new in 1.1.0** | webOS 4, 5 and 6 | 2018 to 2021 | LG's output isn't in their firmware, so USB Audio copies the sound instead, where the TV shows a sound feed.  Not tried yet.  Otherwise the app says so and changes nothing |
| **Already on** | | 42" OLED Flex (LX3Q) | LG turns it on itself.  USB Audio has nothing to change |

We read 27 firmware files, from a 2018 OLED to the 2026 OLEDs and LCDs.  The output appeared with webOS 22 and is in every firmware since, launch firmware and webOS upgrades alike, including webOS 26.  Every LG kernel we have (99 of them) has the USB audio driver: built in on most chips, and LG's own module on a few (the G4 on webOS 26, UR-series LCDs), which USB Audio loads.

**webOS 26 moved the switch.**  There, LG's sound daemon reads it from systemprofile (`audioRenderer.enableUsbSoundOutput`), not from configd's `profile.list`, so versions before 1.0.4 couldn't turn it on there.  Thanks to exkc for pointing that out, after our first survey only checked that the name was still in the daemon.  On webOS 26, USB Audio copies systemprofile's folder (`/var/webos-profile`) into RAM, adds one override file to the copy, and mounts the copy over the folder.  LG's own files stay untouched.  Turning off stock Native LG unmounts the copy when USB Audio holds the last claim.  It picks the method by what the TV's sound daemon reads, not by the version number.

The full survey, and how it was done, is in [docs/firmware-audit.md](docs/firmware-audit.md).  Tried it on another TV?  A [TV report](https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/issues/new?template=tv-report.yml) helps, whether it worked or not.

<p><img src="assets/screenshots/tv-unavailable.png" width="49%" alt="Not available on this TV: this TV's sound daemon doesn't have LG's USB sound output"> <img src="assets/screenshots/tv-flex.png" width="49%" alt="On an OLED Flex: LG turns it on for this TV already, so USB Audio has nothing to change"></p>

## With TiviBro

[TiviBro](https://github.com/ohmybahgosh/TiviBro), the IPTV player, is getting a USB sound switch of its own.  It's the same switch on the TV, so the two apps share it:

- **Either one can turn it on.**  The app shows who did: USB Audio, TiviBro, SSH, or more than one.
- **Neither turns it off under the other.**  Turning it off in one app only removes that app's claim.  USB sound stays on while the other still uses it, and the app says so before you confirm.
- **Uninstalling either one is safe.**  At the next start, a removed app's claim is dropped.  When nobody's left, USB sound turns off.
- **The newest script wins.**  Both apps carry the same script, and the startup hook always runs the newest version either one has.

[docs/shared-switch.md](docs/shared-switch.md) has the details, for anyone building another app that shares it, and [docs/tivibro-setup.md](docs/tivibro-setup.md) is the checklist for TiviBro's side.

<p><img src="assets/screenshots/tv-shared.png" width="49%" alt="Turned on by USB Audio and TiviBro"> <img src="assets/screenshots/tv-confirm-off.png" width="49%" alt="Turn USB sound off?  TiviBro also uses it, so it stays on until TiviBro turns it off too"></p>

## Is it safe?

- **Stock Native LG uses LG's own driver and switch.**  On webOS 22 to 25 it adds one name (`usbSoundOutput`) to the list of features LG's settings service gives every app, through LG's own `setConfigs`, keeping every other entry as it was.  That's the switch LG flips for the OLED Flex.  On webOS 26, where LG moved that switch, the one thing it mounts is a RAM copy of systemprofile's folder with its override added, never LG's own files, and it's gone at the next start without the hook.
- **The stock Native LG override is temporary.**  On webOS 22 to 25, LG's settings service would save that change forever, even after a firmware update changes LG's own list.  USB Audio takes its one entry back out of the saved file right away: backed up first, checked as JSON, compared so that its entry is the only difference, and only when the saved value is exactly what it wrote.  So the name lives in memory only, and the startup hook adds it at every start.  On webOS 26 the copy lives in RAM, so there's nothing saved to clean.
- **Stock Native LG turns on and off live.**  Experimental ALSA compatibility can ask for an audio service restart when turning on or off.  It uses a temporary ALSA override and keeps a recovery copy, ownership record and optional startup consent on disk until cleanup.
- **With stock Native LG, LG switches the sound when you plug in a device.**  USB Audio only switches when you ask (**Use the USB device now**), when it puts back your output after an unplug, and when turning off, so nobody's left in silence.
- **It checks first.**  Where any part is missing, it changes nothing, and LG's own list is never touched on a TV where LG already turns it on.
- **No network requests,** except the update check from the app, against a signed release.  It opens no ports and sends nothing about you or your TV anywhere.
- **Tested on every push** against a fake TV under busybox `sh`, dash and bash.

[SECURITY.md](SECURITY.md) lists everything it does as root.

## Turning it off and uninstalling

**Stock Native LG.**  Turn **USB sound** off in the app or run `sh usb-audio.sh off`.  This first moves the sound back to the output you had before (or TV Speaker), then takes the name out of LG's list and cleans the saved copy (on webOS 26: unmounts the RAM copy), and removes the startup hook.  Restoration uses the live switch without restarting audio services.  If TiviBro also uses it, only USB Audio's claim goes, and USB sound stays on for TiviBro.

**Uninstalling with stock Native LG:** remove it the usual way, from the Homebrew Channel or the TV's app list.  webOS doesn't let an app run anything as it's removed, so USB Audio notices at the next start: it checks that its app is really gone (twice, a few seconds apart, never while the app is updating, and only when the Homebrew Channel's own app is visible too), then turns off exactly like above.  Until that start, the device keeps working.

**Experimental ALSA compatibility.**  Use **USB sound** or **Restore stock audio** and finish Off before updating or uninstalling.  The app asks first if Off needs to restart audio services.  If the app was already removed or replaced, use the [pinned recovery copy](alsa/README.md#use-and-recovery).

If you turned on stock Native LG over SSH without the app, run `sh usb-audio.sh off` before deleting the script.

## Over SSH

`usb-audio.sh` works on its own too.  It's inside the app at `/media/developer/apps/usr/palm/applications/org.ohmybahgosh.usbaudio/assets/usb-audio.sh`, and while USB sound is on, a copy lives in `/var/lib/webosbrew/usb-audio/`, so it keeps working even if the app is removed:

```sh
sh usb-audio.sh status         # on?  who turned it on?  the device, Sound Out, the last start (--json too)
sh usb-audio.sh check          # read-only: would "on" work on this TV, and if not, why
sh usb-audio.sh on             # turn on now and at every start
sh usb-audio.sh off            # stock Native LG: move sound back, then turn off
sh usb-audio.sh use            # switch the sound to the plugged-in USB device now
sh usb-audio.sh test           # a 3 second tone (test left, test right)
sh usb-audio.sh report         # a short report for asking for help
sh usb-audio.sh update-check   # a newer release?  update-install gets it
sh usb-audio.sh changes        # what changed in this version
sh usb-audio.sh output copy    # speakers + USB (output lg: LG's USB output); switches now when it's on
sh usb-audio.sh find-feed      # with something playing: which of the TV's sound feeds to copy
sh usb-audio.sh volume 40      # speakers + USB: the USB device's volume, kept for that device
sh usb-audio.sh set delay 120  # speakers + USB: also eq voice, boost 6, balance -20, night on,
                               #   channels mono, follow on, followstep 3, volcap 60, safevol 10
sh usb-audio.sh measure        # speakers + USB: what each of the TV's sound feeds carries
```

Turned on over SSH, it's listed as turned on by **SSH**, and only `off` over SSH (or the app's switch) removes that claim.

## Experimental ALSA compatibility

For USB devices that need format conversion, the packaged app offers **Native LG with ALSA compatibility** under **Output**.  It was tested on an LG C3 with a SteelSeries Arctis Nova 7P.  Choose it with USB sound off, then turn USB sound on and review the restart prompt.

Startup resume is optional.  If the approved device is absent at boot, plug it in and choose **Resume ALSA compatibility**.  On the tested C3, manual reactivation after reboot without startup consent and explicit Resume after an absent-device boot can return USB volume to 10.

Turn compatibility off before updating or uninstalling.  See the [controls and recovery commands](alsa/README.md).

## FAQ

**Is this LG's own feature?**
Yes.  The output, its menu entry, its help text, the automatic switching and the lip sync are all LG's, in every LG firmware we read from webOS 22 on.  LG turns it on only for the 42" OLED Flex.  USB Audio turns it on the same way for other TVs.

**Will my USB headset work?**
If it works on a computer without installing a driver, it very likely does.  Gaming headsets with a USB dongle, USB speakers, USB sound cards and USB DACs are all USB Audio Class devices.  LG's own help text warns some devices may not work "because of compatibility issues", so test it with **Test sound**.

**Why does Sound Mode say "Not Supported"?**
That's LG's: this output has no sound modes or equalizer, the same as on the OLED Flex.  Use the device's own settings instead.

**My DAC or headset shows up, but there's no sound.**
LG's USB output only ever sends 16-bit sound, and it opens the device directly, so a device that doesn't take 16-bit stays silent: some DACs only take 32-bit (the Topping D10s, SMSL SU-1), and some headsets only take packed 24-bit (the SteelSeries Arctis Nova 7P).  LG's own code does this, the same on the OLED Flex.  USB Audio reads the formats a device takes and says so in the app ("Sound to it: No: it doesn't take 16-bit sound") and in `status`.  On reviewed webOS 26 configurations, [Native LG with ALSA compatibility](#experimental-alsa-compatibility) can convert the playback format while using LG's USB output.  [Speakers + USB](#speakers--usb) plays to these devices, at their own bit depth, and "on" picks it by itself when such a device is plugged in.  With **USB only** on, the TV's speakers stay quiet, so the sound comes from the device alone.  Thanks to alex-martel and akc231, who tracked this down in LG's `libumi`.

**Can I use a USB headset and my soundbar at the same time?**
With LG's USB output, no: Sound Out is one output at a time, as with LG's other outputs, and unplugging the headset puts the soundbar back.  With [Speakers + USB](#speakers--usb) (new in 1.1.0), yes: the TV keeps its Sound Out, speakers or soundbar, and the headset gets a copy.

**Does it pass Dolby Atmos or Dolby Digital through?**
No, USB carries plain PCM.  The TV decodes everything first, so you hear every app and input, but not as a bitstream.

**Does it use the headset's microphone?**
No.  The TV sees it, but USB Audio doesn't use it.

**The Quick Settings Sound Out tile says "Loading...".**
LG's tile does that sometimes with this output.  Close Quick Settings and open it again, or use Settings > Sound > Sound Out.

**Does it survive a firmware update?**
For stock Native LG, the startup hook checks and reapplies the switch if the firmware update keeps root and the Homebrew Channel.  ALSA compatibility checks whether the new configuration is eligible before resuming.

**What about Bluetooth headphones?**
LG supports those already, under Use Wireless Speaker.  USB Audio is for wired USB devices.

**Is it really free?**
Yes.  Free and open source under the [MIT License](LICENSE), with no ads, tracking or accounts.

## Troubleshooting

- **"No root access" in the app:** open the Homebrew Channel once and check it says the system is rooted, then open USB Audio again.
- **USB Device is greyed out in LG's menu:** the device was plugged in before USB sound was on.  Unplug it and plug it in again, or choose **Use the USB device now**.
- **No sound, and Sound to it says the device doesn't take 16-bit sound:** try [Speakers + USB](#speakers--usb) or [experimental ALSA compatibility](#experimental-alsa-compatibility) on a reviewed configuration.
- **No sound, but it says Sound goes to USB:** turn the volume up (some devices start quiet), run **Test sound**, and try the device on a computer.  A USB hub without its own power can be too weak for some devices: plug it into the TV directly.
- **Not available on this TV:** the app says which part is missing.  A [TV report](https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/issues/new?template=tv-report.yml) with **Help and report** helps us see why.
- **Updates says it couldn't check:** the TV needs to reach `github.com`.  USB sound works the same without it.
- **Want it gone completely:** follow [the Off and uninstall steps for your output mode](#turning-it-off-and-uninstalling).

The [wiki's troubleshooting page](https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/wiki/Troubleshooting) has more.

## Languages

The app speaks English, Español and Русский.  It follows the TV's menu language, or the one you pick in **More > Language**.  The changelog is in [Русский](docs/changelog.ru.md) and [Español](docs/changelog.es.md) too, and What's new after an update shows in the app's language.

A translation, or a fix to one, is welcome: LG's own menu names (Sound Out, Use Wired Speaker, USB Device) should read the way LG's menu does in that language.  See [CONTRIBUTING.md](CONTRIBUTING.md).

## Development

The script is POSIX `sh` for busybox, with a small ES5 Node.js helper (`ua.js`) for LG's settings file; the TV app is plain ES5 JavaScript for old webOS browsers.  Everything is tested without a TV:

```sh
sh tests/run.sh busybox                 # the script against a fake TV (also dash and bash)
node tests/check-i18n.js                # every app text in every language
node tests/check-signing.js .cache/tweetnacl-1.0.3-nacl-fast.min.js   # release signatures, after a build
sh webos-app/build.sh                   # the IPK (needs ares-package from @webos-tools/cli)
python3 scripts/screenshots/shoot.py    # the TV screens in a browser (Playwright; UA_LANG=ru or es)
```

Working with an AI assistant?  [docs/ai/GUIDE.md](docs/ai/GUIDE.md) is written for it, and `sh scripts/ai-context.sh` builds one file with the guide and every function in the script.  Each release has it attached too.

## Help and contributing

- **Stuck?**  Ask in [Discussions > Q&A](https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/discussions/new?category=q-a).
- **Something broken?**  Open a [bug report](https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/issues/new?template=bug-report.yml) with the app's **Help and report**.
- **Tried it on your TV?**  A [TV report](https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/issues/new?template=tv-report.yml) helps, whether it worked or not, and tell us which USB device you used.
- **Security problem?**  Report it [privately](https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/security/advisories/new).  [SECURITY.md](SECURITY.md) lists everything it does as root.
- **Code, docs or a translation?**  See [CONTRIBUTING.md](CONTRIBUTING.md).  AI-assisted pull requests are welcome; coding agents read [AGENTS.md](AGENTS.md).

## Thanks

- [Glasshouse](https://github.com/rorygallagher2024/glasshouse), whose code documents the same gate in LG's settings (to hide the option where it's off).
- [webos-usb-dac-audio](https://github.com/Quadry92/webos-usb-dac-audio) and [webos-audiostream-remote](https://github.com/nickvsnetworking/webos-audiostream-remote), for the copy approach and the `hw:0,13` feed that Speakers + USB builds on.
- The [webOS Homebrew project](https://www.webosbrew.org/) and the Homebrew Channel, which make apps like this possible, and [epk2extract](https://github.com/openlgtv/epk2extract), which made reading LG's firmware possible.

## More from OhMyBahGosh

- [LG-USB-2-ETH0](https://github.com/ohmybahgosh/LG-USB-2-ETH0): use a USB Ethernet adapter as the TV's wired port
- [WEBOS-FW-BLOCK](https://github.com/ohmybahgosh/WEBOS-FW-BLOCK): block LG firmware updates and keep your root
- [LG webOS SSH Doctor](https://github.com/ohmybahgosh/LG-WEBOS-SSH-DOCTOR): check and fix SSH on a rooted LG TV
- [ohmybahgosh.dev](https://ohmybahgosh.dev): all the webOS projects, and a Homebrew Channel repository to install them from

## License

[MIT](LICENSE), Copyright (c) 2026 OhMyBahGosh.  Not affiliated with LG Electronics.  LG and webOS are trademarks of their owners.

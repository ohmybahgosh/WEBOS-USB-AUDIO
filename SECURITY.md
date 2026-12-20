# Security

USB Audio runs as root on your TV, through the Homebrew Channel.  This page lists everything it does with that, how its updates are checked, and how to report a problem.

## Reporting a problem

Please don't open a public issue for a security problem.  Use GitHub's private vulnerability reporting on this repository (Security > Report a vulnerability).  You'll get an answer within a few days.

## What it does as root

- **Reads:** configd's settings (`getConfigs`, `fullDump`), on webOS 26 systemprofile's `audioRenderer` profile (`getProfiles`), the sound settings (`getSystemSettings`), `/proc/asound`, `/sys/module/snd_usb_audio`, `/usr/sbin/audiod` (only to look for two words in it, to tell where it reads the switch), `/etc/palm/audiod/audiod_sound_output_config.json`, `/var/preferences/configd_factory_db.json` and the TV's model and versions.
- **Changes one setting:** on webOS 22 to 25, it adds `usbSoundOutput` to configd's `profile.list`, through LG's own `setConfigs`, keeping every other entry as it was.  "Off" takes that one name out again.
- **On webOS 26, mounts one RAM copy:** LG moved the switch to systemprofile there.  It copies `/var/webos-profile` into a small RAM folder (`tmpfs`, named `usb-audio-profile`, at `/tmp/usb-audio/webos-profile`), adds one file to the copy (`override/usb-audio_profile.json`, `{"audioRenderer":{"enableUsbSoundOutput":true}}`), bind-mounts the copy over `/var/webos-profile`, and asks systemprofile to rescan (`debug/rescan`).  If systemprofile doesn't then report it on, it unmounts the copy again.  `/var/webos-profile` itself is never written.  "Off" unmounts every mount of the copy and rescans.  A restart without the hook has no mount.
- **Edits one file (webOS 22 to 25):** it takes its own `profile.list` entry out of `/var/preferences/configd_factory_db.json`, so nothing stays saved.  It only does that when the saved value is exactly what it wrote.  The file is backed up first (the last 3 are kept), checked as JSON, compared so that the only difference is that entry, and moved into place in one step.
- **Speakers + USB (when chosen, or on a TV without LG's output):** it plays a copy of the TV's sound on the USB device, from one of the TV's own capture devices, in the background (`/tmp/usb-audio/copy.pid`).  It only stops the processes it started, never others.  Its settings are in `/var/lib/webosbrew/usb-audio/copy.conf`, read as text and checked, never run.  "Find the TV's sound" records 2 seconds from each of the TV's capture devices, in memory, to see which one carries sound at full speed; `measure` does the same for 3 seconds with the copier.  In this mode LG's settings are never touched.
  - **The copier (`uacopy`):** a program built from [copier/](copier/) (C, with tinyalsa, BSD-3-Clause), shipped in the app as `assets/uacopy` and copied to `/var/lib/webosbrew/usb-audio/uacopy` for the startup hook.  The release workflow builds it from that source and measures it before packing it into the app, so the copier in a release is always the published source.  It runs as root at real-time priority (so the sound doesn't break up) and opens two sound devices: the feed, to read, and the USB device, to play.  It reads its settings from `/tmp/usb-audio/uacopy.conf` (written by the script, read again on a HUP) and, only when set with `set eqfile`, one AutoEQ `ParametricEQ.txt` of up to 64 KB, of which it reads only the `Preamp:` and `Filter` lines.  It writes its figures to `/tmp/usb-audio/uacopy.status`.  It makes no network connection and writes nothing else.
  - **Volume:** it sets the USB device's own volume with `amixer`, capped.  On a device without one, the copier's own volume does it (or, with the older `alsaloop` engine, a software volume control named "USB Audio Copy" on that USB device, from a small ALSA file in `/tmp/usb-audio/asound.conf` given only to its own processes).  The TV's own ALSA config is never changed.
  - **Follow the TV volume:** it subscribes to the TV's volume (`luna://com.webos.service.audio/master/getVolume`, or `luna://com.webos.audio/getVolume` on older webOS, read only) and sets the USB volume to match.
- **Sound Out:** only when you ask ("Use the USB device now"), when turning off (to put the sound back on the output you had before), and after an unplug, when LG picked plain TV Speaker instead of the output you had.
- **Sound Out or the TV's volume, with USB only** (speakers + USB, off unless you turn it on): while the USB device is plugged in, the TV's speakers or soundbar go quiet while the copy keeps playing on the USB device.  Where LG offers headphone output without a jack (webOS 26), Sound Out goes to it; elsewhere, or when LG puts the old output back, the TV's volume goes to 0 (the copy is taken before it).  When the device is unplugged, USB only is turned off, or USB sound is, the output from before comes back (never loud, and only if Sound Out is still headphone) or the volume does (only if the TV is still at 0).  What to put back is kept in `/var/lib/webosbrew/usb-audio/usbonly-prev`.
- **Watches Sound Out while it's on:** a `luna-send` subscription to the sound settings, run in the background (`/tmp/usb-audio/watch.pid`), so it can do that last part.  It stops when USB sound is turned off, and gives up after 5 tries in 10 minutes.
- **Loads LG's own module:** on TVs where USB audio is a module rather than built in, it loads LG's `snd-usb-audio` for the running kernel with `modprobe`.  Never a downloaded one.
- **Plays a test tone** with `paplay`, when you ask.
- **The TV's volume, when the sound comes back from USB:** turning USB sound off, switching to Speakers + USB, or the unplug watcher putting the previous output back makes LG bring that output back at the volume it last had there.  So USB Audio mutes the TV first (`master/muteVolume`, or `com.webos.audio/setMuted`), switches, lowers the volume to `safevol` (10 unless set) if it's higher (`master/setVolume`, or `com.webos.audio/setVolume`), and unmutes it if it wasn't muted before.  It never raises the TV's volume.
- **Its own files:** `/var/lib/webosbrew/usb-audio/` (settings, the copy the startup hook runs, backups, a log) and the startup hook `/var/lib/webosbrew/init.d/50-usb-audio`.  Per-start files go in `/tmp/usb-audio/`, a folder only root can write.

Stock Native LG and Speakers + USB use the operations above.  The optional ALSA compatibility backend adds the root operations below and asks for consent before audio service restarts.

## Experimental ALSA compatibility

The [compatibility backend](alsa/README.md) reads stock ALSA configuration, systemd properties and process and USB metadata.  Its optional probe uses a private temporary config.  With restart consent it writes an owned override and gate under `/tmp/ua-alsa`, publishes a no-clobber link at `/home/root/.asoundrc`, and requests one checked restart of LG's audio pair.  It uses the existing RAM native switch, sends one targeted USB add after arming, and preserves or restores Sound Out with the existing mute and volume protection.  Off disarms and removes only owned state and can request one checked cache-clearing restart.

The private recovery copy, ownership record and optional startup consent live under `/var/lib/webosbrew/usb-audio-alsa`.  The existing startup hook can reconcile expired owned state and resume the approved device with separate consent.  The signed updater requires Off before installation.  See the [ALSA ownership and recovery evidence](docs/development/findings.md#boot-ownership-and-recovery).

## Network

The only network request is the update check, and only when the app is open or you ask: GitHub's latest release of this repository.

## Signed releases

Each release's Homebrew Channel manifest, IPK, script, translated changelogs and `SHA256SUMS` are signed with the project's Ed25519 release key, in minisign's format.  The app only offers an update whose manifest is signed with one of these keys, and only installs that version's own IPK from this repository's releases.  The Homebrew Channel then checks the IPK against the signed SHA-256.

- Release key: `RWSDdHhQ+30EVGuQmNHSpx2sSXxF0eXZ9TxATSIut9OZbk+dcVba3jN3`
- Backup key: `RWT8uEU8hVPvT/mTfk3MR2QRIRfO2Fx3ICGeLnWNY5iV5S377Q7z9I77`

Check a file by hand with `minisign -Vm FILE -P <key>`.  The private keys have never been in this repository.

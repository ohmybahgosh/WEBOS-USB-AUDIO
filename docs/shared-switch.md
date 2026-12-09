# The shared switch: USB Audio and TiviBro

USB Audio and TiviBro can both turn on LG's hidden USB sound output.  It's one switch on the TV (`usbSoundOutput` in configd's `profile.list` on webOS 22 to 25, or `audioRenderer.enableUsbSoundOutput` in systemprofile on webOS 26, through a RAM copy of `/var/webos-profile`), so both apps follow this contract.  Neither one undoes the other, and removing either app never leaves the TV in a half state.

The script that does the work is `usb-audio.sh` (with its helper `ua.js`).  Both apps ship the same two files in their `assets/`, and both run them as root through the Homebrew Channel's `exec` service.  Neither app reimplements the logic: the script is the contract.

## Files

Everything lives in `/var/lib/webosbrew/usb-audio/`:

| File | What it is |
|---|---|
| `owners` | One line per app that wants USB sound on: `org.ohmybahgosh.usbaudio`, `app.tivibro.tv`, or `ssh` (turned on over SSH, never removed by itself). |
| `added` | There when one of the apps added `usbSoundOutput`.  Nobody removes a name LG put there itself (on the OLED Flex, or after a firmware update). |
| `prev-output` | The last Sound Out that wasn't the USB device, so "off" can put the sound back. |
| `usb-audio.sh`, `ua.js` | The copy the startup hook runs.  It's always the newest version any sharing app carries. |
| `updating.<app id>` | A timestamp written while that app updates itself, so its replaced folder isn't taken for an uninstall. |
| `copying` | There while USB sound is on as speakers + USB (a copy of the TV's sound), not LG's output. |
| `copy.conf` | Speakers + USB settings, `name=value` per line: `output`, `feed`, `delay`, `format`, `engine`, `device`, `volcap`, and a `vol_<usb id>` per device. |
| `log`, `last-apply`, `backups/`, `boot.log` | The change log, the last start's result, backups of configd's file, and the hook's output. |

There's one startup hook: `/var/lib/webosbrew/init.d/50-usb-audio`, which runs `usb-audio.sh apply` from the shared folder in the background.

## Commands each app uses

```sh
sh assets/usb-audio.sh status --json             # what to show
sh assets/usb-audio.sh check                     # read-only: can it be turned on here?
sh assets/usb-audio.sh on --owner app.tivibro.tv # add this app's line, turn on, add the hook
sh assets/usb-audio.sh off --owner app.tivibro.tv
sh assets/usb-audio.sh use                       # switch Sound Out to the USB device, when asked
sh assets/usb-audio.sh test [left|right]         # a 3 second tone
sh assets/usb-audio.sh output lg|copy            # LG's USB output, or speakers + USB
```

Speakers + USB is one more way to turn on the same switch: the owners, the hook and the uninstall rules below are the same.  `status --json` says which is on in `output` (`lg` or `copy`), and has a `copy` object (feed, volume, delay, state).

USB Audio's own app passes no `--owner` (run from its own folder, it's `org.ohmybahgosh.usbaudio`).  Any other app always passes `--owner` with its own app id.

## Rules

1. **On** adds the app's line to `owners`, adds the name if it's missing (on webOS 26: mounts the RAM copy), writes the hook and the shared copy, and cleans configd's saved copy.  If LG already turns it on for the TV, it changes nothing.
2. **Off** removes only that app's line.  While any other line is left, USB sound stays on and the hook stays.  The last owner's "off" moves the sound back to `prev-output` first (or `tv_speaker`), then takes the name out and cleans configd's saved copy (on webOS 26: unmounts the RAM copy), and removes the hook and the folder.
3. **Uninstall:** webOS runs nothing when an app is removed.  At the next start, `apply` drops the line of any owner whose app folder is gone.  It only does that when the Homebrew Channel's own app folder is there (the storage is mounted), the app isn't updating, and the folder is still gone a few seconds later.  When no owner is left, it turns off as in rule 2.
4. **Newest copy wins:** at every start and after a self-update, the shared copy is replaced by the newest `usb-audio.sh` (by its `VERSION`) found in a sharing app's `assets/`, with the `ua.js` next to it.  An older script never replaces a newer one.  So a fix shipped in either app reaches the hook.
5. **Self-update:** while an app installs its own update, it writes the current time to `updating.<its app id>` (only if the folder exists), and removes it when done.  A marker older than 15 minutes is ignored.
6. **Never switch the sound by itself.**  Only LG does that when a device is plugged in or out.  Apps switch to USB only when the user asks ("use").

## Versions

Both apps should ship the same `usb-audio.sh` version where they can.  When the script changes, it's released in USB Audio first, and TiviBro picks up that exact file.  The script's `VERSION` is what rule 4 compares.

TiviBro's side, step by step: [tivibro-setup.md](tivibro-setup.md).

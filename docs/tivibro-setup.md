# TiviBro: what to set up for the USB sound switch

This is the TiviBro side of the shared switch.  The full contract is in [shared-switch.md](shared-switch.md).  In short, TiviBro ships the same script as USB Audio, calls it with its own app id, and never touches the shared files itself.

## 1. The app id

TiviBro's app id is `app.tivibro.tv` (its `app/appinfo.json`), and USB Audio already knows it: `SHARERS` in `usb-audio.sh` and the label in `webos-app/src/app.js`.  If the id ever changes, both change in USB Audio first, and a new `usb-audio.sh` goes out before TiviBro ships the change.

## 2. Ship two files, kept up to date by themselves

TiviBro ships these two files from the USB Audio release, unchanged, in its `app/assets/`:

```
app/assets/usb-audio.sh
app/assets/ua.js
```

Nobody copies them by hand.  Set this up once in TiviBro:

1. Copy [tivibro-sync/usb-audio-sync.sh](tivibro-sync/usb-audio-sync.sh) to TiviBro's `scripts/usb-audio-sync.sh`.
2. Copy [tivibro-sync/usb-audio-sync.yml](tivibro-sync/usb-audio-sync.yml) to TiviBro's `.github/workflows/usb-audio-sync.yml`.
3. Run the workflow once (Actions > USB Audio's files > Run workflow), or `sh scripts/usb-audio-sync.sh` locally (needs `gh` and `minisign`).

From then on:

- Every USB Audio release pings TiviBro (`repository_dispatch: usb-audio-release`, sent by USB Audio's notify workflow), and the workflow also checks once a day.
- It downloads both files from the latest release and checks each one's signature against USB Audio's release key or its backup key (the same keys as USB Audio's `SECURITY.md`).  If a signature doesn't check out, nothing changes and the run fails.
- If they differ from TiviBro's copies, it commits the new ones to TiviBro's main through GitHub's API, so the commit is Verified.  TiviBro's next release ships them.

Rules that still apply:

- Keep the two files side by side.  The script finds `ua.js` next to itself, and the "newest copy wins" check skips an `assets/usb-audio.sh` without a `ua.js` beside it.
- Don't edit them in TiviBro.  A fix goes into USB Audio, and the sync brings it over.  The `VERSION` line is what decides which copy the startup hook runs.
- Keep them unminified in the IPK (TiviBro's `scripts/ipk-keep.js`), so they stay byte for byte the same as USB Audio's.
- Don't ship `update.js`.  The `update-*` commands are USB Audio's own updater and TiviBro never calls them.

## 3. Run it through the Homebrew Channel

Every call goes through `luna://org.webosbrew.hbchannel.service/exec` (root), the same way USB Audio does:

```js
webOS.service.request('luna://org.webosbrew.hbchannel.service', {
  method: 'exec',
  parameters: { command: 'sh /media/developer/apps/usr/palm/applications/app.tivibro.tv/assets/usb-audio.sh status --json' },
  onSuccess: function (r) { /* r.stdoutString */ },
  onFailure: function (e) { /* no root, or Homebrew Channel missing */ }
});
```

Use the app's real install path.  Always pass `--owner app.tivibro.tv` on `on` and `off`.  Without it, the script counts the call as SSH, and SSH is never cleaned up by itself.

## 4. The commands TiviBro needs

| What | Command | Notes |
|---|---|---|
| Show the state | `status --json` | Read-only.  Fine to run each time the settings page opens. |
| Can it work here? | `check --json` | Read-only.  Same JSON.  Use `supported` and `fails`. |
| Turn on | `on --owner app.tivibro.tv` | Adds TiviBro's line, adds the name, writes the startup hook. |
| Turn off | `off --owner app.tivibro.tv` | Removes only TiviBro's line.  Stays on if USB Audio or SSH still use it. |
| Send sound to USB | `use` | Only when the user presses a button for it.  Never on its own. |
| Test tone | `test`, `test left`, `test right` | 3 seconds. |

Leave `apply`, `watch`, `sound-event`, `report` and the `update-*` commands alone.  The startup hook and USB Audio run those.

## 5. Read status --json

The fields TiviBro will want:

| Field | Meaning |
|---|---|
| `state` | `on`, `off`, `lg` (LG already turns it on for this TV, like the OLED Flex), or `unavailable` |
| `supported`, `fails` | Whether it can be turned on, and the reasons if not |
| `owners` | Who turned it on: `org.ohmybahgosh.usbaudio`, `app.tivibro.tv`, `ssh` |
| `device.present`, `device.name`, `device.channels`, `device.rates`, `device.playing` | The plugged-in USB device |
| `soundOutput`, `usbOutput` | The current Sound Out, and whether it's the USB device |
| `version` | The script's version, for a support line |

Suggested UI, matching USB Audio:

- One switch: "USB sound output".  On when `state` is `on` or `lg`.  When it's `lg`, show it as on and don't offer "off".
- If `owners` has anyone else, say so ("Also used by USB Audio").  Turning TiviBro's off then keeps it on, so say that before the user confirms.
- Greyed out with the reason when `supported` is false.
- A "Send sound to the USB device" button only when `device.present` is true and `usbOutput` is false.

## 6. Self-update marker

If TiviBro updates itself on the TV (installs its own new IPK), write a marker before and remove it after, so the next start doesn't take the replaced folder for an uninstall:

```sh
D=/var/lib/webosbrew/usb-audio
[ -d "$D" ] && date +%s > "$D/updating.app.tivibro.tv"
# ... install the update ...
rm -f "$D/updating.app.tivibro.tv"
```

Only write it if the folder exists.  A marker older than 15 minutes is ignored.  An update through the Homebrew Channel's own installer doesn't need this.

## 7. Uninstall

Nothing to do.  webOS runs nothing on uninstall, so at the next start the hook sees TiviBro's folder is gone and drops its line.  If no one else uses it, the TV goes back to stock.

## 8. Things TiviBro must not do

- Write to `owners`, `added`, `prev-output`, the hook or configd's files directly.  Always go through the script.
- Switch Sound Out by itself (on start, on play, or when a device is plugged in).  Only LG does that.
- Remove the startup hook or the shared folder on its own "off".
- Turn off the sync workflow.  An older `usb-audio.sh` won't break anything (an older copy never replaces a newer one), but TiviBro's copy won't be used.

## 9. Check it before release

On a test TV with both apps:

1. TiviBro on.  `status --json` shows `owners: ["app.tivibro.tv"]` and the hook is there.
2. USB Audio on too.  Both owners show.  USB Audio's app says "Turned on by USB Audio and TiviBro".
3. TiviBro off.  It stays on for USB Audio.
4. USB Audio off.  The sound goes back to the earlier output, the name and hook are gone.
5. TiviBro on, uninstall TiviBro, restart.  It turns off and the TV is stock.
6. Restart with TiviBro on.  It's still on, and `lastApply.result` is good.

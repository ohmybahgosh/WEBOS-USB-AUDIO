# Native USB Audio Compatibility via ALSA

Experimental, packaged-app support for a single USB playback endpoint on reviewed webOS 26 configurations.  The [C3 findings](../docs/development/findings.md) identify the tested hardware and known limits.

## Use and recovery

With USB sound off, choose **Native LG with ALSA compatibility** under **Output**.  Start from working non-USB audio at low volume.  Turn USB sound on and review the restart prompt.  A device already compatible with Native LG uses that path.  **Armed** means the conversion rule is available for matching playback.

**More → Resume ALSA compatibility at startup** grants separate permission.  If the approved device is absent at boot, the TV keeps a non-USB fallback.  Insert the device and choose **Resume ALSA compatibility**.

Use **USB sound** or **Restore stock audio** to turn compatibility off before changing backends, updating or uninstalling.  If the installed app is unavailable, the owner can use the pinned copy after considering the restart consent.  If recovery reports incomplete state, keep the recovery record for diagnosis.

```sh
sh /var/lib/webosbrew/usb-audio-alsa/usb-audio.sh status --json
sh /var/lib/webosbrew/usb-audio-alsa/usb-audio.sh off --accept-audio-restarts
```

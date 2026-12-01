# Contributing to WEBOS-USB-AUDIO

Thanks for helping.  Reports from real TVs, fixes, translations, docs and code are all welcome.

## Reporting how it went on your TV

Reports from real TVs help most, whether USB Audio worked or not.  In the TV app, choose **Help and report**: the report has your TV's model and versions and the USB device's name, and no IP addresses or account details.  Paste it into a [TV report](https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/issues/new?template=tv-report.yml), or a [bug report](https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/issues/new?template=bug-report.yml) if something's broken.  Over SSH, `sh usb-audio.sh report` prints the same thing.

Say which USB device you used (headset, speaker, DAC, sound card, and its make), and whether the sound, the volume buttons and lip sync worked.  A multichannel sound card or a 96 or 192 kHz DAC is especially interesting: nobody has tried one yet.

Security problems go privately, see [SECURITY.md](SECURITY.md).  Questions and ideas go to [Discussions](https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/discussions), not issues.  Please follow the [code of conduct](CODE_OF_CONDUCT.md).

## Working on the code

- `usb-audio.sh`: the check, the switch and the status, one POSIX `sh` file that runs as root under busybox on the TV.
- `ua.js`: its small ES5 Node.js helper for configd's answers and LG's saved settings file.
- `update.js`: the signed update check.
- `webos-app/src/`: the TV app, plain HTML, CSS and ES5 JavaScript for old webOS browsers.

```sh
sh tests/run.sh busybox          # the script against a fake TV (also dash and bash)
shellcheck -s sh usb-audio.sh tests/run.sh webos-app/build.sh
node tests/check-i18n.js         # every app text in every language
sh webos-app/build.sh --no-package && node tests/check-signing.js .cache/tweetnacl-1.0.3-nacl-fast.min.js
sh webos-app/build.sh            # the IPK (needs ares-package from @webos-tools/cli)
```

The tests run the script against a fake TV in a temporary folder (its own settings service, sound settings, sound cards and saved settings file), so they need no TV and no root, and change nothing on your machine.

Ground rules:

- **LG's own feature, nothing more.**  It adds one name to LG's list (or, on webOS 26, one override to a RAM copy of systemprofile's folder), the way LG turns it on for the OLED Flex.  No drivers, no system files, and LG's own files are never changed.
- **Keep every other entry.**  Many LG services read `profile.list`.  Write the live list with one name added or removed, never a list you made up.
- **Nothing stays saved.**  LG's saved settings file is changed only through `clean_override`, which backs it up and checks it.
- **Nobody left in silence.**  Turning off moves the sound back first.
- **Never touch another app.**  TiviBro shares the switch through [docs/shared-switch.md](docs/shared-switch.md); its claim is never removed by USB Audio.
- **POSIX `sh` for busybox, ES5 for the app and `ua.js`.**  No bashisms; ShellCheck must pass.
- **A test for every change in behavior** in `tests/run.sh`.
- **Write for TV owners.**  Plain words, two spaces between sentences, no em dashes, and a line in `CHANGELOG.md` for anything they'd notice.

AI-assisted pull requests are welcome, held to the same standard as the rest of this project (it was built with AI coding agents too): say in the pull request that AI was used, make sure you understand and have reviewed every change, and test it on a real TV.  Coding agents read [AGENTS.md](AGENTS.md) by themselves.

Open a pull request against `main`; the template lists what to check.

## Translations

The app's text is in `webos-app/src/i18n.js`: one block per language, keyed by the English text, and a `*Script` list that translates the script's messages after an action.  To add a language, copy the `es` block and `esScript`, translate them, and add the language to `NAMES`, `DICTS` and `SCRIPTS`.  The changelog's languages are `docs/changelog.<lang>.md`, with the same items as `CHANGELOG.md`.  `node tests/check-i18n.js` lists anything missing.

Keep `{placeholders}` as they are, two spaces between sentences, and LG's menu names (Sound Out, Use Wired Speaker, USB Device) the way LG's menu shows them in that language.  A translation fix from someone whose TV is set to that language is especially welcome.

## Releases

The maintainer cuts releases by pushing a `v*` tag.  GitHub Actions runs the tests, builds the TV app, signs and publishes the IPK, its Homebrew Channel manifest, `usb-audio.sh`, `ua.js` and `SHA256SUMS`, and tells ohmybahgosh.dev to refresh its Homebrew Channel repository.

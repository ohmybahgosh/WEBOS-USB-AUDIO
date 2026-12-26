# USB Audio for AI assistants

This file is for people who work on USB Audio with an AI assistant (Claude, ChatGPT, Gemini, Copilot, Cursor and the like), and for the assistant itself.  Give your assistant the full knowledge base, not just this page:

- **Download:** <https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/releases/latest/download/usb-audio-for-ai.md> (attached to every release), or run `sh scripts/ai-context.sh` in your clone to write `usb-audio-for-ai.md` from your own checkout.
- **Chat assistants** (claude.ai, ChatGPT, Gemini): attach the file at the start of the conversation, then describe what you want to change.
- **Coding agents** (Claude Code, Codex, Cursor, Copilot agent mode): they read `CLAUDE.md` or `AGENTS.md` in the repository by themselves, which point here.  For a big change, give them the full file too.

The project was built this way itself: with AI coding agents, directed, reviewed and tested by the maintainer on a real TV.  Contributions made with AI are welcome on the same terms: say so in the pull request, understand every change, and test it on a real TV.

The rest of this page is written to the assistant.

---

## What USB Audio is

webOS has a complete USB headset and USB speaker sound output (Settings > Sound > Sound Out > Use Wired Speaker > USB Device), with automatic switching, volume buttons and lip sync.  LG turns it on only for the 42" OLED Flex.  The sound daemon (audiod) offers it when configd's `profile.list` holds `usbSoundOutput` (webOS 22 to 25), or, on webOS 26, when systemprofile's `audioRenderer` profile has `enableUsbSoundOutput` true.  USB Audio turns that on on rooted LG TVs (webOS 22 and newer), at every start, and turns it off again when asked.  `mode()` picks the method by what audiod reads: `configd`, or `profile` on webOS 26, where it bind-mounts a tmpfs copy of `/var/webos-profile` with `override/usb-audio_profile.json` added and has systemprofile rescan (`sp_on`, `sp_off`).  exkc's hackprofiles found the lock first, by a different route, and pointed out the webOS 26 move.  Since 1.1.0 there's a second output, speakers + USB (`COPYING` marker, `copy_*` functions): a background copier plays one of the TV's capture devices (`hw:0,12`, `hw:0,13`, ...) on the USB card, for webOS 4 to 6 or to keep the speakers on.  The engine is USB Audio's own program, `uacopy` (`copier/`, see its README; the script's side is `uacopy_*`, with settings in `$RUN/uacopy.conf` reloaded on HUP), then `alsaloop`, then `arecord | aplay`.  A feed has to run at full speed (`feed_live`, `feed_pos`, `$RUN/feed.slow`).  Handing the sound back from USB goes through `sound_handback` (mute, switch, `safevol`, unmute).  In the tests, `UA_UACOPY` points at `tests/fakebin/uacopy`.  It never kills processes it didn't start, its settings file is parsed, never sourced, and on a TV in that mode LG's switch is never touched.

The parts in this repository:

1. **The script** (`usb-audio.sh`): one POSIX `sh` file, run as root.  Commands: `status` (`--json`), `check`, `on`, `off`, `use`, `test`, `report`, `apply` (the startup hook), `watch` (the unplug watcher), `update-check`, `update-install`, `update-status`, `changes` and `version`.  `on` and `off` take `--owner APP_ID`.  Its state lives in `/var/lib/webosbrew/usb-audio/`, and its startup hook is `/var/lib/webosbrew/init.d/50-usb-audio`.
2. **The helper** (`ua.js`): Node.js, ES5.  It reads configd's answers, cleans USB Audio's entry out of LG's saved settings file, and makes the test tone.
3. **The update check** (`update.js`): asks GitHub for the latest release and only accepts a Homebrew Channel manifest signed with the release key or its backup (minisign's format, checked with TweetNaCl-js).
4. **The TV app** (`webos-app/`): a webOS web app (`org.ohmybahgosh.usbaudio`) that bundles the script, the helper and the update check, and runs the script as root through the Homebrew Channel's exec service (`luna://org.webosbrew.hbchannel.service/exec`).  No service of its own.  `webos-app/build.sh` builds the IPK and its Homebrew Channel manifest.
5. **The tests** (`tests/`): `tests/run.sh` runs the script against a fake TV (`UA_ROOT`) with fake `luna-send`, `modprobe`, `paplay`, `nyx-cmd` and `uname` (`tests/fakebin/`), under busybox `sh`, dash and bash.  `tests/check-i18n.js` checks the translations, `tests/check-signing.js` the release signatures.
6. **Tools** (`scripts/`): `release-sign.js` (signs a release in CI), `screenshots/` (the README screenshots, from `demo.js`), `firmware-audit/survey.sh` (reads LG firmware for the output, results in `docs/firmware-audit.md`), `make-qr.py` (the app's help QR code) and `ai-context.sh` (this knowledge base).
7. **CI and releases** (`.github/workflows/`): `ci.yml` (ShellCheck, the tests on three shells, translations, signatures, an app build, screenshots in each language), `release.yml` (on a `v*` tag: tests, builds and signs the app, publishes it with the script and this knowledge base), `notify-site.yml` (tells ohmybahgosh.dev to refresh its Homebrew Channel repository).

## Rules that are not optional

**It runs as root on someone's TV.**  Never write a system partition, change LG's own files, restart a service or kill a process.  The one mount allowed is the webOS 26 RAM copy of `/var/webos-profile`: never write the real folder (systemprofile saves what it merges, so a file left there would stay on), and unmount it with `umount -l` for every mount of `usb-audio-profile`, since the TV's mounts are shared.  Every change needs a way back, and a start without the hook must always be a stock TV.  SECURITY.md lists everything the app is allowed to do as root; keep it true.

**`profile.list` is shared.**  About a dozen LG services read it.  Always write the live list plus or minus `usbSoundOutput`, every other entry kept in order (`with_flag`, `without_flag`), never a list made up.  Never add `gaming`.  Never take the name out where LG ships it (`stock_get` reads LG's own layers).

**LG's saved settings file is touched one way only.**  configd saves every `setConfigs` in `/var/preferences/configd_factory_db.json`, which would keep the list forever, even after a firmware update.  `clean_override` takes USB Audio's own entry out again: backed up, checked, only when the value is exactly what it wrote, moved into place in one step.  Don't write that file any other way.

**Never switch Sound Out by itself**, except the three cases SECURITY.md lists: `use` (when asked), `off` (back to the previous output first, so nobody is left in silence), and the unplug watcher putting back the output you had when LG picks plain TV Speaker.

**The shared switch with TiviBro is a contract** ([docs/shared-switch.md](../shared-switch.md)).  `owners` has one line per app.  `off` removes only its own line, and the last one out turns it off.  A missing app folder is an uninstall only when `app_gone` agrees (the apps' storage is mounted, no update marker, still gone a few seconds later).  The newest `usb-audio.sh` any sharing app carries is the one the hook runs (`refresh_copy`).

**POSIX `sh` under busybox.**  No bashisms: no `[[ ]]`, arrays, `local`, `echo -e` or `function`.  No `A && B || C` (ShellCheck's SC2015): write an `if`.  Don't let a pipe close early (`head`, or `awk` with `exit`): GitHub's runners ignore SIGPIPE, and the writer's error lands in the output.  Use `awk 'NR == 1'`.  Every `luna-send` reads `< /dev/null`.

**Everything goes through the paths at the top**, so the tests can move them under `UA_ROOT`.  `luna-send`, `modprobe`, `paplay`, `nyx-cmd` and `uname` go through `UA_LUNA`, `UA_MODPROBE`, `UA_PAPLAY`, `UA_NYX` and `UA_UNAME`.

**One network request.**  The update check is the only one.  It must only accept a manifest signed with a key in `update.js`.  Don't add keys, loosen the check, or add any other request.  Never commit a private key: `node tests/check-signing.js` fails if one is in the repository.

**The TV app is plain ES5**, and so is `ua.js`.  Old webOS browsers and Node.js run them: no `let`, `const`, arrow functions, template literals, classes, `async`, `?.`, `??` or CSS grid.  It works with the remote alone (arrows, OK, Back) and with the Magic Remote pointer.  Back closes an overlay, then exits.

**Every text the app shows is translated.**  English, Russian and Spanish (`webos-app/src/i18n.js`, picked from the TV's menu language or the Language row).  Text in `app.js` goes through `T('English text', { placeholder: value })`, and the English text is the key in each language's dictionary.  The script's messages after an action (and a start's result) are translated by each language's `*Script` patterns, line by line.  New or changed text needs a translation in every language, or `node tests/check-i18n.js` fails.  The script's own output, the log and `report` stay English.  LG's menu names (Sound Out, Use Wired Speaker, USB Device) follow LG's menu in that language.

**Writing style for anything a person reads** (README, CHANGELOG, script output, app text, issue forms): plain words for TV owners, not developers; two spaces between sentences; never an em dash (use a colon, a comma or a new sentence).  Say what happens and what to do next.

## How a change is made

1. Read the parts you will touch.  Each function has a comment above it; keep it accurate.
2. Make the change in the right place (see "Where things go").
3. Add or update a test in `tests/run.sh`: a `test_name()` function using the fake TV (`plug`, `restart`, `app_install`, `run`, `run_app`, `json`, `field`) and checks (`check "what" has "text"`, `lacks`, `is`, `live_is_ours`, `live_is_stock`, `db_clean`), and its name in the list at the bottom.
4. Run the checks:

   ```sh
   sh tests/run.sh busybox        # closest to the TV; also dash and bash
   sh tests/run.sh busybox off    # only tests whose name contains "off"
   shellcheck -s sh usb-audio.sh tests/run.sh webos-app/build.sh
   node tests/check-i18n.js       # every app text translated
   sh webos-app/build.sh --no-package && node tests/check-signing.js .cache/tweetnacl-1.0.3-nacl-fast.min.js
   ```

5. Anything a user would notice: a line in `CHANGELOG.md` (and the same item in `docs/changelog.es.md` and `docs/changelog.ru.md`), and the README.
6. If you can, try it on a real TV, and say which model and webOS version in the pull request.
7. Don't change `VERSION`, tag or publish releases.  The maintainer does that.

## Where things go

| You want to | Do it in |
|---|---|
| Add a check before turning on | `check_all` and a reason in `why`, the app's `why()` in `app.js`, a pattern in each `*Script` list, and a test |
| Change what happens at every start | `cmd_apply` (one try, never a loop; the result goes to `last`) |
| Change turning on or off | `cmd_on`, `cmd_off` and `undo`.  Keep the shared switch rules |
| Change the unplug watcher | `watch_start`, `watch_stop`, `cmd_watch` and `sound_event` |
| Change the remote's volume on LG's USB output | `lgvol_watch`, `lgvol_event` and `lgvol_ctl` (which control, if any) |
| Change `status` | `gather`, `status_json` (the app) and `status_text` (people).  Keep both in step |
| Add something to the app | A row in `webos-app/src/index.html` (`data-action`), an entry in `actions` in `app.js`, its text in `i18n.js`, and styles in `style.css` |
| Change the app's text | `T()` in `app.js` (or `index.html`), and the same English key in every language of `i18n.js` |
| Change what the app looks like | `webos-app/src/`, then the README screenshots: `scripts/screenshots/shoot.py` (with `demo.js` for new data) |
| Change the release | `.github/workflows/release.yml`, `webos-app/build.sh`, `webos-app/gen-manifest.js` |

## Testing without a TV

`tests/run.sh` builds a fake TV under a temporary `UA_ROOT`: configd's layers and saved file from `tests/fixtures/`, a fake `luna-send` that keeps the live list in `$UA_ROOT/.live`, and `/proc/asound` for a plugged-in device (`plug`).  `restart` acts out a TV restart: configd starts again from LG's layers plus its saved file.  `UA_WAIT`, `UA_UNPLUG_WAIT`, `UA_GONE_WAIT`, `UA_WATCH_TRIES` and `UA_WATCH_RETRY` shorten the waits, and `UA_RELEASE_BASE` with `UA_RELEASE_PUBKEY` points the update check at a test server (`tests/fakebin/fake-release.js`).  These are for tests only.

To preview the TV app in a desktop browser, build it (`sh webos-app/build.sh --no-package`) and open `webos-app/dist/index.html` with `scripts/screenshots/demo.js` loaded first: it answers the script's commands with made-up TVs (`?tv=playing`, `on`, `off`, `plugged`, `shared`, `flex`, `module`, `unavailable`).  `scripts/screenshots/shoot.py` takes the README screenshots with Playwright; `UA_LANG=ru` or `es` shows the app as on a TV set to that language.  Keep the data made up.

## Things that look like bugs but are on purpose

- The name lives in memory only (webOS 22 to 25).  After `on`, configd's saved copy is cleaned, so a restart without the hook starts stock.  That's why the hook runs at every start.
- `on` doesn't switch the sound.  LG switches to a USB device when one is plugged in; one plugged in before USB sound was on shows greyed out until it's plugged in again, or `use` is pressed.
- Sound Mode and the equalizer show "Not Supported" on this output.  That's LG's own behavior, the same as on the OLED Flex.
- On the OLED Flex, LG ships `usbSoundOutput` itself (state `lg`), and USB Audio changes nothing.  On webOS 26 that's also true for the StanbyME screens.
- On webOS 26, `status` shows a mount of `usb-audio-profile` over `/var/webos-profile` and in every app's sandbox.  That's mount propagation, not a leak: `off` removes them all.
- On a few chips (the G4 on webOS 26, UR-series LCDs) the USB audio driver is LG's own module: `on` and the hook load it with `modprobe`, never another module.
- `status --json` reports `webos` as LG's release number (10.x is webOS 25, 11.x is webOS 26); the app turns it into the marketing number.

## Asking for a change

A prompt that works well, after attaching the knowledge base:

> I want USB Audio to *(the change)*.  On the TV, people should see *(what changes in `status`, the app or the log)*.  Follow the rules in the knowledge base: POSIX `sh` for busybox, `profile.list` only ever plus or minus `usbSoundOutput`, nothing that can't be undone, the shared switch with TiviBro, every app text translated, a test in `tests/run.sh`, and the README and CHANGELOG.  First list the functions and files you'll change and why, then show the changes.

Ask your assistant to show you its plan before it writes code, and paste back the test output if anything fails.

# AGENTS.md

Instructions for AI coding agents (Claude Code, Codex, Cursor, Copilot and others) working in this repository.  Read [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md) too: SECURITY.md lists everything the app is allowed to do as root.  The full guide, with where things go and how to test without a TV, is [docs/ai/GUIDE.md](docs/ai/GUIDE.md); `sh scripts/ai-context.sh` builds it into one file with every function in the script.

## Native ALSA invariants

- `0bab1b6` is the latest hardware-validated functional checkpoint.  The evidence applies to the documented C3 setup.  Before replacing a safeguard, show equivalent behavior and regressions for the failure it addressed, with owner-run evidence where LG behavior is involved.  See [the evidence and its limits](docs/development/findings.md).
- Keep the volatile, no-clobber override inert until the confirmed stock service invocation can authorize device-zero USB playback at PCM open.  Preserve raw capture and unrelated PCMs.  Keep the managed tmpfs generation and verify expiry separately from the decision to resume.  See [playback evidence](docs/development/findings.md#playback-and-configuration) and [boot evidence](docs/development/findings.md#boot-ownership-and-recovery).
- Journal intent before one scoped restart and verify fresh invocations of both active stock services.  Record completion before checking conversion eligibility.  Keep Off independent of playback readiness, the probe and activation fingerprints.  The pinned copy must recover its owned state without the installed app or shared script.  See [restart evidence](docs/development/findings.md#restart-discovery-and-sound-out) and [recovery evidence](docs/development/findings.md#boot-ownership-and-recovery).
- Rediscover only the verified attached interface once after arming.  Let LG handle ordinary reconnects.  Observe asynchronous route changes, preserve a later non-USB choice, and cap only the final fallback using the existing mute-aware handback.  See [routing evidence](docs/development/findings.md#restart-discovery-and-sound-out).

## Repository rules

- `usb-audio.sh` is plain POSIX `sh` that runs as root under busybox on the TV.  No bashisms (`[[ ]]`, arrays, `local`, `echo -e`), no `A && B || C` (use `if`), and don't let a pipe close early (`head`, or `awk` with `exit`): GitHub's runners ignore SIGPIPE, and the writer's error lands in the output.  Use `awk 'NR == 1'`.
- `ua.js` is the script's helper for configd's answers and LG's saved settings file.  It's ES5 for the TV's old Node.js: no `let`, `const`, arrow functions or template literals.
- Everything the script reads goes through the paths at the top, so the tests can move them under `UA_ROOT`.  `luna-send`, `modprobe`, `paplay`, `nyx-cmd` and `uname` go through `UA_LUNA`, `UA_MODPROBE`, `UA_PAPLAY`, `UA_NYX` and `UA_UNAME`.  Every `luna-send` reads `< /dev/null`: on the TV it otherwise eats the script's input.
- On webOS 26 (`MODE=profile`) the switch is systemprofile's `audioRenderer.enableUsbSoundOutput`, turned on only through the RAM copy in `sp_on`/`sp_off`.  Never write the real `/var/webos-profile`.
- `profile.list` is read by about a dozen LG services.  Always write the live list plus or minus `usbSoundOutput`, every other entry kept in order (`with_flag`, `without_flag`), never a list made up.  Never add `gaming`.  Never take the name out of a list where LG ships it (`stock_get`).
- LG's saved settings file (`/var/preferences/configd_factory_db.json`) is only ever changed through `clean_override`: backed up, checked, only USB Audio's own entry removed, moved into place in one step.  Don't write it any other way.
- Never switch Sound Out by itself, except the cases SECURITY.md lists: `use`, `off` (back to the previous output first), the unplug watcher putting the previous output back, and USB only (headphone output where LG has it without a jack, and back, never loud, only if it is still headphone).
- The shared switch with TiviBro is a contract ([docs/shared-switch.md](docs/shared-switch.md)): `off` removes only its own owner line, and never treat a missing app folder as an uninstall unless `app_gone` agrees.
- The only network request is the update check (`update.js`), and it must only accept a manifest signed with a key in `update.js` (the release key or its backup).  Don't add keys, loosen that check, or add any other request.  Never commit a private key: `node tests/check-signing.js` fails if one is in the repository.
- The TV app (`webos-app/src/`) is plain ES5.  App text goes through `T()`, with its translation in every language of `webos-app/src/i18n.js` (`node tests/check-i18n.js` checks).  A message the script prints after an action needs a pattern in each `*Script` list there.
- Text people read: plain words, two spaces between sentences, no em dashes.
- Before you finish: `sh tests/run.sh busybox` (and `dash`, `bash`), `shellcheck -s sh` and `node tests/check-signing.js` pass, a test covers the change, and `CHANGELOG.md` and `README.md` cover anything a user would notice.
- Don't bump `VERSION`, tag, or publish releases.  The maintainer does that.
- Say in the pull request that AI was used, and test on a real TV (model and webOS version).

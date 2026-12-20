#!/bin/sh
# Tests for usb-audio.sh against a fake TV: a temporary folder holds
# audiod, its config, /proc/asound, configd's saved file and the Homebrew
# Channel's app, with stand-ins for luna-send (a small configd), modprobe,
# paplay, uname and nyx-cmd.  Nothing outside it is touched.  Needs node
# (the script's helper) and python3 (the fake configd and the checks).
#
#   tests/run.sh [busybox|dash|bash] [NAME-FILTER]
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
FIX="$HERE/fixtures"
SHELL_NAME=${1:-busybox}
FILTER=${2:-}
case "$SHELL_NAME" in busybox) SH="busybox sh" ;; *) SH=$SHELL_NAME ;; esac
pass=0; fail=0; failed=''
PATH0=$PATH
NODE0=$(command -v node)

APPD=/media/developer/apps/usr/palm/applications
KERNEL=5.4.268-329.ptl4tv.5

setup() {
    T=$(mktemp -d "${TMPDIR:-/tmp}/uatest.XXXXXX")
    export PATH="$PATH0"
    export UA_ROOT="$T/root" UA_FAKE_ROOT=1 UA_WAIT=0 UA_GONE_WAIT=0 UA_NOWATCH=1 UA_UNPLUG_WAIT=0 UA_USBONLY_WAIT=0
    export UA_LUNA="$HERE/fakebin/luna-send" UA_MODPROBE="$HERE/fakebin/modprobe" UA_PAPLAY="$HERE/fakebin/paplay"
    export UA_UNAME="$HERE/fakebin/uname" UA_NYX="$HERE/fakebin/nyx-cmd" UA_NODE="$NODE0"
    export UA_MOUNT="$HERE/fakebin/mount" UA_UMOUNT="$HERE/fakebin/umount" UA_SP_WAIT=0
    export UA_ARECORD="$HERE/fakebin/arecord" UA_APLAY="$HERE/fakebin/aplay" UA_ALSALOOP="$HERE/fakebin/alsaloop" UA_AMIXER="$HERE/fakebin/amixer"
    export UA_NOCOPY=1 UA_COPY_RETRY=0
    unset UA_COPY_ONCE FAKE_ALSALOOP_FAIL FAKE_ARECORD_FAIL FAKE_COPY_SECS FAKE_UNDERRUNS UA_UACOPY FAKE_UACOPY_EXIT
    unset FAKE_MOUNT_FAIL FAKE_SP_NONE FAKE_RESCAN_IGNORED FAKE_RESCAN_FAIL FAKE_PROFILE_DETACH_PEERS
    unset FAKE_SUB_HOLD UA_WATCH_TRIES UA_WATCH_RETRY
    unset FAKE_CONFIGD_DOWN FAKE_SET_FAIL FAKE_SOUND_FAIL FAKE_SOUND_DELAY FAKE_MOD_FAIL FAKE_INSTALL_FAIL FAKE_SIG FAKE_IPK_URL FAKE_IPK_V FAKE_CL_SIG
    unset UA_RELEASE_BASE UA_API_BASE UA_RELEASE_PUBKEY
    mkdir -p "$UA_ROOT/usr/sbin" "$UA_ROOT/etc/palm/audiod" "$UA_ROOT/var/preferences" "$UA_ROOT/var/run/nyx" \
        "$UA_ROOT/var/lib/webosbrew/init.d" "$UA_ROOT/proc/asound" "$UA_ROOT/sys/module/snd_usb_audio" "$UA_ROOT/tmp" \
        "$UA_ROOT$APPD/org.webosbrew.hbchannel"
    printf 'ELF\001 mSupportUsbSoundOutput usbSoundOutput is not supported\000gaming\n' > "$UA_ROOT/usr/sbin/audiod"
    printf '{"soundOutputList":[{"name":"tv_speaker"},{"name":"usb_speaker","postProcessing":"not_use"}]}\n' > "$UA_ROOT/etc/palm/audiod/audiod_sound_output_config.json"
    cp "$FIX/cards-none" "$UA_ROOT/proc/asound/cards"
    cp "$FIX/cards-none" "$UA_ROOT/.cards-none"
    cp "$FIX/configd_factory_db-stock.json" "$UA_ROOT/var/preferences/configd_factory_db.json"
    cp "$FIX/stock.list" "$UA_ROOT/.live"
    cp "$FIX/fullDump-c2.json" "$UA_ROOT/.fulldump"
    echo tv_speaker_external_arc > "$UA_ROOT/.sound"
    echo '{"id":"org.webosbrew.hbchannel"}' > "$UA_ROOT$APPD/org.webosbrew.hbchannel/appinfo.json"
    printf '{"webos_release":"10.3.1","webos_manufacturing_version":"33.31.68"}\n' > "$UA_ROOT/var/run/nyx/os_info.json"
    : > "$UA_ROOT/.luna.log"
}
teardown() {
    _wp=$(cat "$UA_ROOT/tmp/usb-audio/watch.pid" 2>/dev/null)
    [ -n "$_wp" ] && kill "$_wp" 2>/dev/null
    pkill -f "$T/root" 2>/dev/null
    [ -n "${REL_PID:-}" ] && kill "$REL_PID" 2>/dev/null
    REL_PID=''
    rm -rf "$T"
}
# A pretend GitHub with release VERSION, signed by a key made for this run
release() {
    node "$HERE/fakebin/fake-release.js" "$1" "$T/rel.ready" &
    REL_PID=$!
    _w=0
    while [ ! -s "$T/rel.ready" ] && [ $_w -lt 50 ]; do sleep 0.1; _w=$((_w + 1)); done
    _port=$(cut -d ' ' -f 1 "$T/rel.ready")
    export UA_RELEASE_BASE="http://127.0.0.1:$_port/rel" UA_API_BASE="http://127.0.0.1:$_port/api"
    UA_RELEASE_PUBKEY=$(cut -d ' ' -f 2 "$T/rel.ready")
    export UA_RELEASE_PUBKEY
}
upd_state() { cat "$UA_ROOT/tmp/usb-audio/self-update/state.json" 2>/dev/null; }
# The detached install, done or failed, within about 10 seconds
wait_install() {
    _w=0
    while [ $_w -lt 100 ]; do
        case "$(upd_state)" in *'"done"'*|*'"failed"'*) return 0 ;; esac
        sleep 0.1; _w=$((_w + 1))
    done
}

# The app installed, its copy of the script run from its folder
app_install() {
    mkdir -p "$UA_ROOT$APPD/org.ohmybahgosh.usbaudio/assets"
    echo '{"id":"org.ohmybahgosh.usbaudio"}' > "$UA_ROOT$APPD/org.ohmybahgosh.usbaudio/appinfo.json"
    cp "$ROOT/usb-audio.sh" "$ROOT/ua.js" "$UA_ROOT$APPD/org.ohmybahgosh.usbaudio/assets/"
}
plug() {
    cp "$FIX/cards-usb" "$UA_ROOT/proc/asound/cards"
    mkdir -p "$UA_ROOT/proc/asound/card2/pcm0p/sub0"
    cp "$FIX/stream0-usb" "$UA_ROOT/proc/asound/card2/stream0"
    printf 'state: RUNNING\nowner_pid   : 1234\n' > "$UA_ROOT/proc/asound/card2/pcm0p/sub0/status"
}
# A restart: configd starts from LG's layers plus its saved file
restart() {
    python3 -c "import json,sys
d=json.load(open(sys.argv[1]))
s=[x for x in open(sys.argv[3]).read().split('\n') if x]
if 'profile.list' in d.get('com.webos.service.config',{}).get('usrDefined',[]): s=d['profile']['list']
open(sys.argv[2],'w').write(''.join(x+'\n' for x in s))" "$UA_ROOT/var/preferences/configd_factory_db.json" "$UA_ROOT/.live" "$FIX/stock.list"
    rm -rf "$UA_ROOT/tmp/usb-audio"
    : > "$UA_ROOT/.luna.log"
}

run() { OUT=$($SH "$ROOT/usb-audio.sh" "$@" 2>&1); RC=$?; }
run_app() { OUT=$($SH "$UA_ROOT$APPD/org.ohmybahgosh.usbaudio/assets/usb-audio.sh" "$@" 2>&1); RC=$?; }
run_data() { OUT=$($SH "$UA_ROOT/var/lib/webosbrew/usb-audio/usb-audio.sh" "$@" 2>&1); RC=$?; }
json() { run status --json; printf '%s' "$OUT" > "$T/s.json"; }
has() { printf '%s' "$OUT" | grep -q -F -- "$1"; }
lacks() { ! has "$1"; }
field() { python3 -c "import json,sys; d=json.load(open(sys.argv[1]))
for k in sys.argv[2].split('.'): d=d[k]
print(json.dumps(d))" "$T/s.json" "$1"; }
is() { [ "$1" = "$2" ]; }
live() { cat "$UA_ROOT/.live"; }
stock_plus() { cat "$FIX/stock.list"; echo usbSoundOutput; }
live_is_stock() { [ "$(live)" = "$(cat "$FIX/stock.list")" ]; }
live_is_ours() { [ "$(live)" = "$(stock_plus)" ]; }
DB() { echo "$UA_ROOT/var/preferences/configd_factory_db.json"; }
# configd's file holds no profile.list, and otherwise what it held at the start
db_clean() { python3 -c "import json,sys; a=json.load(open(sys.argv[1])); b=json.load(open(sys.argv[2])); sys.exit(0 if a==b else 1)" "$(DB)" "$FIX/configd_factory_db-stock.json"; }
db_same_as() { python3 -c "import json,sys; a=json.load(open(sys.argv[1])); b=json.load(open(sys.argv[2])); sys.exit(0 if a==b else 1)" "$(DB)" "$1"; }
DATA() { echo "$UA_ROOT/var/lib/webosbrew/usb-audio"; }
HOOK() { echo "$UA_ROOT/var/lib/webosbrew/init.d/50-usb-audio"; }
sound() { cat "$UA_ROOT/.sound"; }
called() { grep -q -- "$1" "$UA_ROOT/.luna.log"; }
not_called() { ! called "$1"; }
# shellcheck disable=SC2012 # our own names
backups() { ls "$(DATA)/backups" 2>/dev/null | wc -l | tr -d ' '; }
valid_json() { python3 -c "import json,sys; json.load(open(sys.argv[1]))" "$T/s.json"; }

check() {
    _what=$1; shift
    if "$@"; then :; else echo "    not ok: $_what"; CASE_OK=0; fi
}
t() {
    case "$1" in *"$FILTER"*) ;; *) return ;; esac
    CASE_OK=1
    setup
    $2
    if [ $CASE_OK = 0 ]; then printf '    output: %s\n' "$OUT" | head -20; fi
    teardown
    if [ $CASE_OK = 1 ]; then pass=$((pass + 1)); echo "ok   $1"; else fail=$((fail + 1)); failed="$failed $1"; echo "FAIL $1"; fi
}

# ---------------------------------------------------------------- cases

test_fresh() {
    json
    check "valid JSON" valid_json
    check "state off" is "$(field state)" '"off"'
    check "supported" is "$(field supported)" true
    check "no device" is "$(field device.present)" false
    check "sound out" is "$(field soundOutput)" '"tv_speaker_external_arc"'
    run check
    check "check says yes" has "Yes: this TV supports it"
    check "check exits 0" is "$RC" 0
    check "nothing set" not_called setConfigs
    check "no state folder" test ! -e "$(DATA)"
}

test_check_audiod() {
    printf 'ELF nothing here\n' > "$UA_ROOT/usr/sbin/audiod"
    run check
    check "refused" is "$RC" 1
    check "says audiod" has "audiod) doesn't know"
    run on
    check "on refused" is "$RC" 1
    check "nothing set" not_called setConfigs
    check "list unchanged" live_is_stock
}
test_check_output() {
    echo '{"soundOutputList":[{"name":"tv_speaker"}]}' > "$UA_ROOT/etc/palm/audiod/audiod_sound_output_config.json"
    run on
    check "refused" is "$RC" 1
    check "says usb_speaker" has "no usb_speaker output"
    check "nothing set" not_called setConfigs
}
test_check_kernel() {
    rmdir "$UA_ROOT/sys/module/snd_usb_audio"
    run on
    check "refused" is "$RC" 1
    check "says kernel" has "no USB audio driver"
    check "nothing set" not_called setConfigs
    check "no modprobe" not_called modprobe
}
test_check_configd() {
    export FAKE_CONFIGD_DOWN=1
    run on
    check "refused" is "$RC" 1
    check "says configd" has "configd didn't answer"
}
test_check_node() {
    # A node that doesn't work is the same as none
    export UA_NODE="$UA_ROOT/no-node"
    printf '#!/bin/sh\nexit 127\n' > "$UA_NODE"; chmod +x "$UA_NODE"
    run on
    check "refused" is "$RC" 1
    check "nothing set" not_called setConfigs
}
test_check_stock() {
    echo '{"returnValue":true,"configs":[{"/etc/configd/layers/base":{"airplay.json":{"data":{}}}}]}' > "$UA_ROOT/.fulldump"
    run on
    check "refused" is "$RC" 1
    check "says layers" has "don't say what LG ships"
    check "nothing set" not_called setConfigs
}

test_on() {
    run on
    check "exit 0" is "$RC" 0
    check "says on" has "USB sound is on"
    check "list is stock plus the name, same order" live_is_ours
    check "override cleaned, rest kept" db_clean
    check "hook" test -x "$(HOOK)"
    check "hook runs the kept copy" grep -q '^S=/var/lib/webosbrew/usb-audio/usb-audio.sh$' "$(HOOK)"
    # shellcheck disable=SC2016 # the literal text
    check "hook runs apply" grep -q 'sh "$S" apply' "$(HOOK)"
    check "copies kept" test -f "$(DATA)/usb-audio.sh"
    check "helper kept" test -f "$(DATA)/ua.js"
    check "owner ssh" is "$(cat "$(DATA)/owners")" ssh
    check "added" test -f "$(DATA)/added"
    check "prev output" is "$(cat "$(DATA)/prev-output")" tv_speaker_external_arc
    check "logged" grep -q flag-added "$(DATA)/log"
    check "backup made" test "$(backups)" -ge 1
    json
    check "state on" is "$(field state)" '"on"'
    check "override none" is "$(field override)" '"none"'
    check "owners" is "$(field owners)" '["ssh"]'
}

test_on_twice() {
    run on
    : > "$UA_ROOT/.luna.log"
    run on
    check "exit 0" is "$RC" 0
    check "no second set" not_called setConfigs
    check "one name" is "$(grep -cx usbSoundOutput "$UA_ROOT/.live")" 1
    check "one owner" is "$(wc -l < "$(DATA)/owners" | tr -d ' ')" 1
}

test_on_keeps_other_entries() {
    # A list another tool changed live (an extra entry, another order)
    printf 'zzz\naudioRenderer\nhome\nextra\n' > "$UA_ROOT/.live"
    run on
    check "exit 0" is "$RC" 0
    check "kept and appended" is "$(live | tr '\n' ,)" "zzz,audioRenderer,home,extra,usbSoundOutput,"
    # Not stock (+ name): configd's saved copy is someone else's value, kept
    check "says left alone" has "another tool saved"
    check "override kept" grep -q '"zzz"' "$(DB)"
}

test_flex() {
    cp "$FIX/fullDump-flex.json" "$UA_ROOT/.fulldump"
    stock_plus > "$UA_ROOT/.live"
    run on
    check "exit 0" is "$RC" 0
    check "says LG" has "LG already turned"
    check "nothing set" not_called setConfigs
    check "no hook" test ! -e "$(HOOK)"
    check "no state folder" test ! -e "$(DATA)"
    json
    check "state lg" is "$(field state)" '"lg"'
}

test_adopt() {
    # The research TV: set by hand, saved as an override, exactly stock + the name
    cp "$FIX/configd_factory_db-ours.json" "$(DB)"
    stock_plus > "$UA_ROOT/.live"
    json
    check "state on before" is "$(field state)" '"on"'
    check "override ours" is "$(field override)" '"ours"'
    run on
    check "exit 0" is "$RC" 0
    check "no set" not_called setConfigs
    check "override cleaned" db_clean
    check "adopted" grep -q flag-adopted "$(DATA)/log"
    check "added" test -f "$(DATA)/added"
    check "backup of the old file" grep -rq '"profile.list"' "$(DATA)/backups"
}

test_other_override() {
    cp "$FIX/configd_factory_db-other.json" "$(DB)"
    cp "$FIX/configd_factory_db-other.json" "$T/other.json"
    restart
    run on
    check "exit 0" is "$RC" 0
    check "left alone" db_same_as "$T/other.json"
    json
    check "status other" is "$(field override)" '"other"'
}

test_module() {
    rmdir "$UA_ROOT/sys/module/snd_usb_audio"
    mkdir -p "$UA_ROOT/lib/modules/$KERNEL/kernel/sound/usb"
    : > "$UA_ROOT/lib/modules/$KERNEL/kernel/sound/usb/snd-usb-audio.ko"
    json
    check "kernel module" is "$(field kernel)" '"module"'
    run on
    check "exit 0" is "$RC" 0
    check "modprobe" called "modprobe snd_usb_audio"
    check "loaded" test -d "$UA_ROOT/sys/module/snd_usb_audio"
}
test_module_fails() {
    rmdir "$UA_ROOT/sys/module/snd_usb_audio"
    mkdir -p "$UA_ROOT/usr/lib/modules/$KERNEL"
    : > "$UA_ROOT/usr/lib/modules/$KERNEL/snd-usb-audio.ko"
    export FAKE_MOD_FAIL=1
    run on
    check "refused" is "$RC" 1
    check "says module" has "module didn't load"
    check "nothing set" not_called setConfigs
}

test_set_fails() {
    export FAKE_SET_FAIL=1
    run on
    check "refused" is "$RC" 1
    check "no hook" test ! -e "$(HOOK)"
    check "list unchanged" live_is_stock
}

test_off() {
    run on
    plug
    echo usb_speaker > "$UA_ROOT/.sound"
    : > "$UA_ROOT/.luna.log"
    run off
    check "exit 0" is "$RC" 0
    check "sound back" is "$(sound)" tv_speaker_external_arc
    # The sound is moved before the name goes
    _s=$(grep -n setSystemSettings "$UA_ROOT/.luna.log" | awk -F: 'NR == 1 { print $1 }')
    _c=$(grep -n setConfigs "$UA_ROOT/.luna.log" | awk -F: 'NR == 1 { print $1 }')
    check "sound first" test "${_s:-99}" -lt "${_c:-0}"
    check "list stock" live_is_stock
    check "override cleaned" db_clean
    check "hook gone" test ! -e "$(HOOK)"
    check "state folder gone" test ! -e "$(DATA)"
    json
    check "state off" is "$(field state)" '"off"'
}
test_off_safe_volume() {
    run on
    plug
    echo usb_speaker > "$UA_ROOT/.sound"
    echo 40 > "$UA_ROOT/.tv-volume"
    : > "$UA_ROOT/.luna.log"
    run off
    check "exit 0" is "$RC" 0
    check "volume lowered" is "$(cat "$UA_ROOT/.tv-volume")" 10
    _m=$(grep -n 'mute":true' "$UA_ROOT/.luna.log" | awk -F: 'NR == 1 { print $1 }')
    _s=$(grep -n setSystemSettings "$UA_ROOT/.luna.log" | awk -F: 'NR == 1 { print $1 }')
    check "muted before switching" test "${_m:-99}" -lt "${_s:-0}"
    check "unmuted after" test ! -e "$UA_ROOT/.tv-muted"
}
test_off_quiet_volume_kept() {
    run on
    plug
    echo usb_speaker > "$UA_ROOT/.sound"
    echo 6 > "$UA_ROOT/.tv-volume"
    : > "$UA_ROOT/.tv-muted"
    run off
    check "quiet one kept" is "$(cat "$UA_ROOT/.tv-volume")" 6
    check "stays muted" test -e "$UA_ROOT/.tv-muted"
}
test_off_default_speaker() {
    run on
    rm -f "$(DATA)/prev-output"
    echo usb_speaker > "$UA_ROOT/.sound"
    run off
    check "tv speaker" is "$(sound)" tv_speaker
}
test_off_sound_fails() {
    run on
    echo usb_speaker > "$UA_ROOT/.sound"
    export FAKE_SOUND_FAIL=1
    run off
    check "refused" is "$RC" 1
    check "flag kept" live_is_ours
    check "hook kept" test -e "$(HOOK)"
    check "owners kept" test -s "$(DATA)/owners"
}
test_off_lg_entry() {
    # A firmware update made LG ship the name itself: off never removes LG's
    run on
    cp "$FIX/fullDump-flex.json" "$UA_ROOT/.fulldump"
    run off
    check "exit 0" is "$RC" 0
    check "LG's name kept" grep -qx usbSoundOutput "$UA_ROOT/.live"
}
test_off_tivibro() {
    run on
    printf 'app.tivibro.tv\n' >> "$(DATA)/owners"
    run off
    check "exit 0" is "$RC" 0
    check "says still on" has "Still on, for: app.tivibro.tv"
    check "flag kept" live_is_ours
    check "hook kept" test -e "$(HOOK)"
    check "only tivibro left" is "$(cat "$(DATA)/owners")" app.tivibro.tv
    # TiviBro's own off then turns it off
    run off --owner app.tivibro.tv
    check "now off" live_is_stock
    check "hook gone" test ! -e "$(HOOK)"
}
test_owner_bad() {
    run on --owner '../x'
    check "refused" is "$RC" 1
}

test_restart_apply() {
    run on
    restart
    # Without an override, configd starts with LG's list
    check "stock after restart" live_is_stock
    run_data apply
    check "exit 0" is "$RC" 0
    check "back on" live_is_ours
    check "override cleaned again" db_clean
    check "last apply" grep -q " on (saved copy: cleaned)" "$(DATA)/last-apply"
    json
    check "lastApply" has '"result":"on (saved copy: cleaned)"'
}
test_restart_without_hook() {
    # A start without the hook (failsafe, or the hook removed by hand)
    run on
    restart
    check "stock TV" live_is_stock
}
test_apply_no_settings() {
    run apply
    check "exit 0" is "$RC" 0
    check "nothing called" not_called setConfigs
    check "nothing written" test ! -e "$(DATA)"
}
test_apply_configd_late() {
    run on
    restart
    export FAKE_CONFIGD_DOWN=1
    run_data apply
    check "exit 0" is "$RC" 0
    check "noted" grep -q "configd didn't answer" "$(DATA)/last-apply"
}
test_apply_firmware_changed() {
    run on
    restart
    printf 'ELF\n' > "$UA_ROOT/usr/sbin/audiod"
    run_data apply
    check "nothing set" not_called setConfigs
    check "noted" grep -q "doesn't know" "$(DATA)/last-apply"
}

test_uninstall() {
    app_install
    run_app on
    check "owner is the app" is "$(cat "$(DATA)/owners")" org.ohmybahgosh.usbaudio
    rm -rf "$UA_ROOT$APPD/org.ohmybahgosh.usbaudio"
    restart
    stock_plus > "$UA_ROOT/.live"
    run_data apply
    check "exit 0" is "$RC" 0
    check "turned off" live_is_stock
    check "hook gone" test ! -e "$(HOOK)"
    check "state gone" test ! -e "$(DATA)"
}
test_uninstall_no_storage() {
    app_install
    run_app on
    rm -rf "$UA_ROOT$APPD/org.ohmybahgosh.usbaudio" "$UA_ROOT$APPD/org.webosbrew.hbchannel"
    restart
    run_data apply
    check "still on" live_is_ours
    check "hook kept" test -e "$(HOOK)"
}
test_uninstall_during_update() {
    app_install
    run_app on
    date +%s > "$(DATA)/updating.org.ohmybahgosh.usbaudio"
    rm -rf "$UA_ROOT$APPD/org.ohmybahgosh.usbaudio"
    restart
    run_data apply
    check "still on" live_is_ours
    check "owner kept" is "$(cat "$(DATA)/owners")" org.ohmybahgosh.usbaudio
}
test_uninstall_ssh_never() {
    run on
    restart
    run_data apply
    check "ssh owner stays" is "$(cat "$(DATA)/owners")" ssh
    check "on" live_is_ours
}
test_uninstall_tivibro_stays() {
    app_install
    run_app on
    printf 'app.tivibro.tv\n' >> "$(DATA)/owners"
    mkdir -p "$UA_ROOT$APPD/app.tivibro.tv"; echo '{}' > "$UA_ROOT$APPD/app.tivibro.tv/appinfo.json"
    rm -rf "$UA_ROOT$APPD/org.ohmybahgosh.usbaudio"
    restart
    run_data apply
    check "on for tivibro" live_is_ours
    check "only tivibro" is "$(cat "$(DATA)/owners")" app.tivibro.tv
}
test_app_update_refreshes_copy() {
    app_install
    run_app on
    sed 's/^VERSION="[^"]*"/VERSION="9.9.9"/' "$ROOT/usb-audio.sh" > "$UA_ROOT$APPD/org.ohmybahgosh.usbaudio/assets/usb-audio.sh"
    restart
    run_data apply
    check "copy is newer" grep -q 'VERSION="9.9.9"' "$(DATA)/usb-audio.sh"
}

test_copy_from_tivibro() {
    # TiviBro carries a newer script: the hook's copy takes it, and an older
    # one never replaces a newer one
    app_install
    run_app on
    _tb="$UA_ROOT$APPD/app.tivibro.tv/assets"
    mkdir -p "$_tb"; echo '{}' > "$UA_ROOT$APPD/app.tivibro.tv/appinfo.json"
    sed 's/^VERSION="[^"]*"/VERSION="99.0.0"/' "$ROOT/usb-audio.sh" > "$_tb/usb-audio.sh"; cp "$ROOT/ua.js" "$_tb/"
    restart
    run_data apply
    check "took tivibro's newer copy" grep -q 'VERSION="99.0.0"' "$(DATA)/usb-audio.sh"
    sed 's/^VERSION="[^"]*"/VERSION="0.9.0"/' "$ROOT/usb-audio.sh" > "$_tb/usb-audio.sh"
    restart
    run_data apply
    check "older never replaces newer" grep -q 'VERSION="99.0.0"' "$(DATA)/usb-audio.sh"
}
test_copy_needs_helper() {
    app_install
    run_app on
    _tb="$UA_ROOT$APPD/app.tivibro.tv/assets"
    mkdir -p "$_tb"
    sed 's/^VERSION="[^"]*"/VERSION="99.0.0"/' "$ROOT/usb-audio.sh" > "$_tb/usb-audio.sh"
    restart
    run_data apply
    check "no ua.js next to it: not taken" grep -q "$(grep -m1 '^VERSION=' "$ROOT/usb-audio.sh")" "$(DATA)/usb-audio.sh"
}

test_use() {
    run on
    run use
    check "no device refused" is "$RC" 1
    plug
    run use
    check "exit 0" is "$RC" 0
    check "usb out" is "$(sound)" usb_speaker
    check "prev kept" is "$(cat "$(DATA)/prev-output")" tv_speaker_external_arc
    check "says device" has "USB Audio Device"
}
test_use_off() {
    plug
    run use
    check "refused when off" is "$RC" 1
    check "sound unchanged" is "$(sound)" tv_speaker_external_arc
}
test_never_switches_by_itself() {
    plug
    run on
    restart
    run_data apply
    check "sound unchanged" is "$(sound)" tv_speaker_external_arc
    check "never set" not_called setSystemSettings
}

test_device_status() {
    run on
    plug
    json
    check "present" is "$(field device.present)" true
    check "name" is "$(field device.name)" '"USB Audio Device"'
    check "channels" is "$(field device.channels)" '"2"'
    check "rates" is "$(field device.rates)" '"48000"'
    check "playing" is "$(field device.playing)" true
    run status
    check "text" has "USB device: USB Audio Device (card 2, 2 channels, 48000 Hz, playing)"
}

test_tone() {
    run test
    check "exit 0" is "$RC" 0
    check "paplay" called "paplay .*tone.wav"
    check "wav size" is "$(wc -c < "$UA_ROOT/tmp/usb-audio/tone.wav" | tr -d ' ')" $((44 + 48000 * 3 * 4))
    run test middle
    check "bad side refused" is "$RC" 1
}

test_backups_kept() {
    run on
    _i=0
    while [ $_i -lt 5 ]; do
        restart; sleep 1; run_data apply; _i=$((_i + 1))
    done
    check "three at most" test "$(backups)" -le 3
}

test_only_own_files() {
    : > "$T/mark"
    sleep 1
    app_install
    run_app on
    plug
    run use
    restart
    run_data apply
    run off
    # Everything written is the state folder (now gone), the hook (gone),
    # tmp/usb-audio, configd's file, the fake's own files and the app we installed
    _w=$(cd "$UA_ROOT" && find . -newer "$T/mark" -type f | grep -v \
        -e '^\./\.live$' -e '^\./\.sound$' -e '^\./\.luna\.log$' \
        -e '^\./var/preferences/configd_factory_db\.json$' \
        -e '^\./tmp/usb-audio/' -e "^\./media/developer/apps/usr/palm/applications/org\.ohmybahgosh\.usbaudio/" \
        -e '^\./proc/asound/')
    check "no other files: $_w" is "$_w" ''
    check "no leftover .new" test ! -e "$(DB).new"
}

test_report() {
    run on
    run report
    check "exit 0" is "$RC" 0
    check "model" has "OLED65C2PUA"
    check "chip" has "chip: o22"
    check "changes" has "flag-added"
}

test_helper() {
    _n=$NODE0
    check "bad json" sh -c "printf 'nope' | '$_n' '$ROOT/ua.js' list 2>/dev/null; [ \$? = 2 ]"
    check "not a list" sh -c "printf '{\"returnValue\":true,\"configs\":{\"profile.list\":\"x\"}}' | '$_n' '$ROOT/ua.js' list 2>/dev/null; [ \$? = 4 ]"
    check "missing" sh -c "printf '{\"returnValue\":true,\"configs\":{}}' | '$_n' '$ROOT/ua.js' list 2>/dev/null; [ \$? = 3 ]"
    check "failed call" sh -c "printf '{\"returnValue\":false}' | '$_n' '$ROOT/ua.js' list 2>/dev/null; [ \$? = 2 ]"
    # The other layout: the file named in the key
    check "file in key" sh -c "printf '{\"returnValue\":true,\"configs\":[{\"/etc/configd/layers/base.profile.json\":{\"data\":{\"list\":[]}}},{\"/etc/configd/layers/product/default/o22.profile.json\":{\"data\":{\"list\":[\"a\",\"b\"]}}}]}' | '$_n' '$ROOT/ua.js' stock | tr '\n' , | grep -qx 'found,a,b,'"
}


test_update_newer() {
    release 9.9.9
    run update-check
    check "exit 0" is "$RC" 0
    check "newer" has '"newer":true'
    check "latest" has '"latest":"9.9.9"'
    check "notes" has 'Something new'
    check "this app's url" has "org.ohmybahgosh.usbaudio_9.9.9_all.ipk"
}
test_update_same() {
    release 1.0.0
    run update-check
    check "not newer" has '"newer":false'
    run update-install
    check "refused" is "$RC" 1
    check "says nothing newer" has nothing-newer
}
test_update_lang() {
    release 9.9.9
    run update-check es
    check "spanish notes" has 'Algo nuevo'
    kill "$REL_PID" 2>/dev/null; rm -f "$T/rel.ready"
    export FAKE_CL_SIG=tampered
    release 9.9.9
    run update-check es
    check "tampered notes dropped" lacks 'notesLang'
    check "still offered" has '"newer":true'
}
test_update_bad_signature() {
    for _h in none other-key tampered; do
        export FAKE_SIG=$_h
        release 9.9.9
        run update-check
        check "$_h refused" has bad-signature
        kill "$REL_PID" 2>/dev/null; rm -f "$T/rel.ready"
    done
    run update-install
    check "install refused" is "$RC" 1
}
test_update_wrong_url() {
    export FAKE_IPK_URL='http://127.0.0.1:1/evil.ipk'
    release 9.9.9
    run update-check
    check "refused" has unexpected-url
    unset FAKE_IPK_URL
    kill "$REL_PID" 2>/dev/null; rm -f "$T/rel.ready"
    # An older release's IPK dressed up as the newest
    export FAKE_IPK_V=1.0.0
    release 9.9.9
    run update-check
    check "older ipk refused" has unexpected-url
}
test_update_install() {
    app_install
    run_app on
    release 9.9.9
    run update-check
    run update-install
    check "started" has '"starting"'
    wait_install
    check "done" eval "upd_state | grep -q '\"done\"'"
    check "installed through the Homebrew Channel" called "hbchannel.service/install"
    check "signed sha256" called "abababab"
    # It opens the app again 2 seconds after it's done
    _w=0; while ! called '"updated":"9.9.9"' && [ $_w -lt 50 ]; do sleep 0.1; _w=$((_w + 1)); done
    check "app opened again" called '"updated":"9.9.9"'
    check "no uninstall marker left" test ! -e "$(DATA)/updating.org.ohmybahgosh.usbaudio"
    check "logged" grep -q 'app-updated 9.9.9' "$(DATA)/log"
    check "flag untouched" live_is_ours
}
test_update_install_fails() {
    release 9.9.9
    run update-check
    export FAKE_INSTALL_FAIL=1
    run update-install
    wait_install
    check "failed" eval "upd_state | grep -q '\"failed\"'"
    check "reason" eval "upd_state | grep -q 'Invalid file checksum'"
    check "not opened again" not_called '"updated"'
}
test_update_check_edited() {
    # A check answer changed by hand afterwards isn't installed
    release 9.9.9
    run update-check
    sed -i 's#"ipkUrl":"[^"]*"#"ipkUrl":"https://example.com/x.ipk"#' "$UA_ROOT/tmp/usb-audio/self-update/check.json"
    run update-install
    check "refused" has bad-check
    check "nothing installed" not_called "hbchannel.service/install"
}
test_changes() {
    run changes 1.0.0
    check "section" has "Turns on LG's hidden USB sound output"
    check "no other heading" lacks "## ["
}

unplug() { cp "$FIX/cards-none" "$UA_ROOT/proc/asound/cards"; }
test_unplug_restores() {
    # LG picks plain TV Speaker after an unplug: the output from before comes back
    run on
    plug; echo usb_speaker > "$UA_ROOT/.sound"
    unplug; echo tv_speaker > "$UA_ROOT/.sound"
    printf '35\n' > "$UA_ROOT/.tv-volume"
    printf '8\n' > "$UA_ROOT/.tv-volume-tv_speaker_external_arc"
    run sound-event usb_speaker tv_speaker
    check "previous output back" is "$(sound)" tv_speaker_external_arc
    check "final output keeps its quiet volume" is "$(cat "$UA_ROOT/.tv-volume")" 8
    check "no volume write to the intermediate output" not_called setVolume
    check "logged" grep -q 'sound-restored tv_speaker -> tv_speaker_external_arc' "$(DATA)/log"
}
test_usb_playback_with_capture_only() {
    run on
    plug
    mkdir -p "$UA_ROOT/proc/asound/card3/pcm0c/sub0"
    printf 'Capture:\n  Format: S16_LE\n' > "$UA_ROOT/proc/asound/card3/stream0"
    printf ' 3 [Input         ]: USB-Audio - USB Microphone\n' > "$T/input-card"
    cat "$T/input-card" "$FIX/cards-usb" > "$UA_ROOT/proc/asound/cards"
    json
    check "selects playback when the microphone appears first" is "$(field device.card)" '"2"'

    unplug
    cat "$T/input-card" >> "$UA_ROOT/proc/asound/cards"
    printf 'tv_speaker\n' > "$UA_ROOT/.sound"
    printf '40\n' > "$UA_ROOT/.tv-volume"
    : > "$UA_ROOT/.tv-muted"
    run sound-event usb_speaker tv_speaker
    check "remaining microphone does not block handback" is "$(sound)" tv_speaker_external_arc
    check "volume is capped" is "$(cat "$UA_ROOT/.tv-volume")" 10
    check "mute is preserved" test -f "$UA_ROOT/.tv-muted"
    check "last output is preserved" is "$(cat "$(DATA)/prev-output")" tv_speaker_external_arc
    json
    check "no playback device is present" is "$(field device.present)" false
}
test_unplug_lg_right() {
    run on
    unplug; echo tv_speaker_external_arc > "$UA_ROOT/.sound"
    : > "$UA_ROOT/.luna.log"
    run sound-event usb_speaker tv_speaker_external_arc
    check "nothing set" not_called setSystemSettings
}
test_unplug_speaker_is_fallback() {
    printf 'tv_speaker\n' > "$UA_ROOT/.sound"
    run on
    unplug
    printf '35\n' > "$UA_ROOT/.tv-volume"
    run sound-event usb_speaker tv_speaker
    check "speaker stays selected" is "$(sound)" tv_speaker
    check "final speaker volume is capped" is "$(cat "$UA_ROOT/.tv-volume")" 10
}
test_unplug_event_after_reconnect() {
    run on
    unplug
    printf 'usb_speaker\n' > "$UA_ROOT/.sound"
    printf '40\n' > "$UA_ROOT/.tv-volume"
    run sound-event usb_speaker tv_speaker
    check "USB stays selected" is "$(sound)" usb_speaker
    check "USB volume stays at its remembered level" is "$(cat "$UA_ROOT/.tv-volume")" 40
}
test_by_hand_kept() {
    # Chosen by hand with the device still plugged in: kept, and remembered
    run on
    plug; echo tv_speaker > "$UA_ROOT/.sound"
    run sound-event usb_speaker tv_speaker
    check "kept" is "$(sound)" tv_speaker
    check "remembered" is "$(cat "$(DATA)/prev-output")" tv_speaker
}
test_user_change_remembered() {
    run on
    echo external_optical > "$UA_ROOT/.sound"
    run sound-event tv_speaker_external_arc external_optical
    check "remembered" is "$(cat "$(DATA)/prev-output")" external_optical
    run sound-event external_optical usb_speaker
    check "usb never remembered" is "$(cat "$(DATA)/prev-output")" external_optical
}
test_event_when_off() {
    run sound-event tv_speaker external_optical
    check "nothing written" test ! -e "$(DATA)"
}
test_watch_loop() {
    run on
    plug
    printf 'usb_speaker\nunplug\ntv_speaker\n' > "$UA_ROOT/.sound-events"
    unset UA_NOWATCH
    export UA_WATCH_TRIES=1 UA_WATCH_RETRY=0
    run watch
    check "exit 0" is "$RC" 0
    check "restored after the unplug" is "$(sound)" tv_speaker_external_arc
    check "no pid left" test ! -e "$UA_ROOT/tmp/usb-audio/watch.pid"
}
test_watch_started_and_stopped() {
    unset UA_NOWATCH
    export FAKE_SUB_HOLD=1
    run on
    _w=0; while [ ! -s "$UA_ROOT/tmp/usb-audio/watch.pid" ] && [ $_w -lt 30 ]; do sleep 0.1; _w=$((_w + 1)); done
    _pid=$(cat "$UA_ROOT/tmp/usb-audio/watch.pid" 2>/dev/null)
    check "watcher running" kill -0 "${_pid:-999999}"
    json
    check "status says watching" is "$(field watching)" true
    run off
    sleep 0.3
    # Gone, or a zombie nobody reaps (a container's first process may not)
    check "watcher stopped" eval "! kill -0 ${_pid:-999999} 2>/dev/null || grep -q '^[0-9]* ([^)]*) Z' /proc/${_pid:-999999}/stat"
    check "off" live_is_stock
}

# ---------------------------------------------------------------- webOS 26
# audiod reads the switch from systemprofile; LG's own value is off
setup26() {
    printf 'ELF\001 enableUsbSoundOutput usbSoundOutput is not supported\000\n' > "$UA_ROOT/usr/sbin/audiod"
    mkdir -p "$UA_ROOT/var/webos-profile/override" "$UA_ROOT/var/webos-profile/platform"
    echo '{"broadcastIp":{"support":true}}' > "$UA_ROOT/var/webos-profile/override/pbs_profile.json"
    echo '{"audioRenderer":{"support":true,"enableUsbSoundOutput":false}}' > "$UA_ROOT/var/webos-profile/platform/profile.json"
    echo false > "$UA_ROOT/.sp-stock"
    echo false > "$UA_ROOT/.sp-state"
    : > "$UA_ROOT/proc/mounts"
    mkdir -p "$UA_ROOT/proc/self"
    printf '1 0 0:1 / / rw - rootfs rootfs rw\n' > "$UA_ROOT/proc/self/mountinfo"
    cp -a "$UA_ROOT/var/webos-profile" "$T/sp.orig"
    printf '{"webos_release":"11.2.0","webos_manufacturing_version":"43.21.94"}\n' > "$UA_ROOT/var/run/nyx/os_info.json"
}
sp_on_now() { [ "$(cat "$UA_ROOT/.sp-state")" = true ]; }
sp_off_now() { [ "$(cat "$UA_ROOT/.sp-state")" = false ]; }
no_mounts() { ! grep -q usb-audio-profile "$UA_ROOT/proc/mounts"; }
sp_untouched() { diff -r "$T/sp.orig" "$UA_ROOT/var/webos-profile" >/dev/null; }
# A restart: RAM and mounts are gone, systemprofile starts from its folder
restart26() {
    : > "$UA_ROOT/proc/mounts"
    rm -f "$UA_ROOT/.sp-bind"
    rm -rf "$UA_ROOT/tmp/usb-audio"
    cat "$UA_ROOT/.sp-stock" > "$UA_ROOT/.sp-state"
    : > "$UA_ROOT/.luna.log"
}

test_p26_on() {
    setup26
    run on
    check "exit 0" is "$RC" 0
    check "says on" has "USB sound is on"
    check "systemprofile says on" sp_on_now
    check "copy mounted" grep -q "^usb-audio-profile $UA_ROOT/var/webos-profile " "$UA_ROOT/proc/mounts"
    check "the copy has the override" grep -q enableUsbSoundOutput "$UA_ROOT/tmp/usb-audio/webos-profile/override/usb-audio_profile.json"
    check "the copy keeps LG's files" test -f "$UA_ROOT/tmp/usb-audio/webos-profile/override/pbs_profile.json"
    check "LG's folder itself untouched" sp_untouched
    check "configd not written" not_called setConfigs
    check "configd's file untouched" db_clean
    check "hook" test -x "$(HOOK)"
    json
    check "state on" is "$(field state)" '"on"'
    check "mode" is "$(field mode)" '"profile"'
    check "flagLive" is "$(field flagLive)" true
    run status
    check "status on" has "USB sound: On"
}
test_p26_off() {
    setup26
    run on
    plug
    echo usb_speaker > "$UA_ROOT/.sound"
    run off
    check "exit 0" is "$RC" 0
    check "sound back" is "$(sound)" tv_speaker_external_arc
    check "systemprofile says off" sp_off_now
    check "unmounted everywhere" no_mounts
    check "LG's folder untouched" sp_untouched
    check "hook gone" test ! -e "$(HOOK)"
    check "state folder gone" test ! -e "$(DATA)"
}
test_p26_restart_apply() {
    setup26
    run on
    restart26
    check "stock after restart" sp_off_now
    run_data apply
    check "exit 0" is "$RC" 0
    check "back on" sp_on_now
    check "last apply" grep -q " on " "$(DATA)/last-apply"
    check "LG's folder untouched" sp_untouched
}
test_p26_restart_without_hook() {
    setup26
    run on
    restart26
    check "stock TV" sp_off_now
    check "nothing mounted" no_mounts
    check "LG's folder untouched" sp_untouched
}
test_p26_uninstall() {
    setup26
    app_install
    run_app on
    rm -rf "$UA_ROOT$APPD/org.ohmybahgosh.usbaudio"
    restart26
    run_data apply
    check "exit 0" is "$RC" 0
    check "off" sp_off_now
    check "nothing mounted" no_mounts
    check "hook gone" test ! -e "$(HOOK)"
    check "state gone" test ! -e "$(DATA)"
}
test_p26_flex() {
    setup26
    echo true > "$UA_ROOT/.sp-stock"
    echo true > "$UA_ROOT/.sp-state"
    run on
    check "exit 0" is "$RC" 0
    check "says LG" has "LG already"
    check "nothing mounted" no_mounts
    check "no hook" test ! -e "$(HOOK)"
}
test_p26_not_taken() {
    setup26
    export FAKE_RESCAN_IGNORED=1
    run on
    check "fails" test "$RC" != 0
    check "says so" has "systemprofile didn't take it"
    check "nothing left mounted" no_mounts
    check "LG's folder untouched" sp_untouched
    check "no hook" test ! -e "$(HOOK)"
}
test_p26_mount_fails() {
    setup26
    export FAKE_MOUNT_FAIL=1
    run on
    check "fails" test "$RC" != 0
    check "nothing mounted" no_mounts
    check "LG's folder untouched" sp_untouched
    check "still off" sp_off_now
}
test_p26_no_profile() {
    setup26
    export FAKE_SP_NONE=1
    run check
    check "not supported" test "$RC" != 0
    check "says why" has "audioRenderer"
    json
    check "unavailable" is "$(field state)" '"unavailable"'
    check "fail code" is "$(field fails)" '["profile"]'
}
test_p26_check() {
    setup26
    run check
    check "exit 0" is "$RC" 0
    check "says systemprofile" has "systemprofile"
    check "nothing mounted" no_mounts
}

# ---------------------------------------------------------------- speakers + USB
# The TV's own capture devices, as arecord -l lists them on a C2
feeds_c2() {
    cat > "$UA_ROOT/.arecord-l" <<'EOF'
**** List of CAPTURE Hardware Devices ****
card 0: o22 [o22], device 9: o22 Capture 9 [o22 Capture 9]
card 0: o22 [o22], device 10: o22 Capture 10 [o22 Capture 10]
card 0: o22 [o22], device 12: o22 Capture 12 [o22 Capture 12]
card 0: o22 [o22], device 13: o22 Capture 13 [o22 Capture 13]
card 0: o22 [o22], device 14: Mic Capture [Mic Capture]
EOF
}
# A webOS 6 TV: audiod without LG's USB output, no node, and feeds
old_tv() {
    printf 'ELF\001 nothing usb here\000\n' > "$UA_ROOT/usr/sbin/audiod"
    printf '{"soundOutputList":[{"name":"tv_speaker"}]}\n' > "$UA_ROOT/etc/palm/audiod/audiod_sound_output_config.json"
    printf '{"webos_release":"6.5.3","webos_manufacturing_version":"03.53.45"}\n' > "$UA_ROOT/var/run/nyx/os_info.json"
    export UA_NODE="$T/no-node"
    feeds_c2
}
# A USB card that can play: card 2, device 0, with or without a volume control
usb_dac() {
    plug
    echo "1b3f:2008" > "$UA_ROOT/proc/asound/card2/usbid"
    mkdir -p "$UA_ROOT/dev/snd"
    : > "$UA_ROOT/dev/snd/pcmC2D0p"
    if [ "${1:-mixer}" = mixer ]; then echo PCM > "$UA_ROOT/.mixer-ctl"; else rm -f "$UA_ROOT/.mixer-ctl"; fi
}
audio_log() { cat "$UA_ROOT/.audio.log" 2>/dev/null; }
copy_run_once() { UA_COPY_ONCE=1 UA_NOCOPY='' $SH "$ROOT/usb-audio.sh" copy-run > /dev/null 2>&1; }

test_copy_old_tv_on() {
    old_tv
    run check
    check "check ok" is "$RC" 0
    check "says speakers + USB" has "speakers + USB is"
    run on
    check "exit 0" is "$RC" 0
    check "says speakers + USB" has "speakers + USB"
    check "copying marker" test -f "$(DATA)/copying"
    check "hook" test -x "$(HOOK)"
    check "owner" is "$(cat "$(DATA)/owners")" ssh
    check "LG's list untouched" live_is_stock
    check "configd not written" not_called setConfigs
    json
    check "state on" is "$(field state)" '"on"'
    check "output copy" is "$(field output)" '"copy"'
    check "lg unsupported" is "$(field lgSupported)" false
    check "supported" is "$(field supported)" true
    check "copy supported" is "$(field copy.supported)" true
    check "feed is 0,12 first" is "$(field copy.feed)" '"0,12"'
    check "mic left out" lacks "Mic Capture"
}
test_copy_old_tv_no_feed() {
    old_tv
    : > "$UA_ROOT/.arecord-l"
    run on
    check "fails" test "$RC" != 0
    check "says why" has "no sound feed"
    check "no hook" test ! -e "$(HOOK)"
    json
    check "unavailable" is "$(field state)" '"unavailable"'
    check "copy fails" is "$(field copy.fails)" '["feed"]'
}
test_copy_chosen_on_lg_tv() {
    feeds_c2
    run output copy
    check "saved" has "speakers + USB"
    run on
    check "exit 0" is "$RC" 0
    check "copying" test -f "$(DATA)/copying"
    check "LG's flag not added" live_is_stock
    check "no added marker" test ! -e "$(DATA)/added"
    json
    check "output copy" is "$(field output)" '"copy"'
    check "lg supported" is "$(field lgSupported)" true
}
# A DAC that only takes 24-bit (packed) or 32-bit, like the Arctis Nova 7P
# (S24_3LE) or the Topping D10s (S32_LE): LG's output can't play to it
dac_no16() {
    usb_dac
    sed -i "/^Playback:/,/^Capture:/s/Format: S16_LE/Format: ${1:-S24_3LE}/" "$UA_ROOT/proc/asound/card2/stream0"
}
test_on_picks_copy_without_16bit() {
    feeds_c2
    dac_no16 S24_3LE
    run on
    check "exit 0" is "$RC" 0
    check "says why" has "doesn't take 16-bit sound (S24_3LE)"
    check "copying" test -f "$(DATA)/copying"
    check "LG's flag not added" live_is_stock
    json
    check "json formats" is "$(field device.formats)" '"S24_3LE"'
    check "json not 16-bit" is "$(field device.sixteenBit)" false
    run status
    check "status explains" has "only sends 16-bit"
    run report
    check "report formats" has "formats S24_3LE"
}
# The SMSL SU-1's playback list from issue #3: 32-bit and DSD only
test_formats_su1_dsd() {
    feeds_c2
    usb_dac
    awk '/^Playback:/ { print; print "  Status: Stop"; print "  Interface 1"; print "    Altset 1"; print "    Format: S32_LE"; print "    Channels: 2"; print "    Rates: 44100, 48000, 96000"; print "  Interface 1"; print "    Altset 3"; print "    Format: SPECIAL DSD_U32_BE"; print "    Channels: 2"; print "    Rates: 44100, 48000"; skip = 1; next } /^Capture:/ { skip = 0 } !skip' "$UA_ROOT/proc/asound/card2/stream0" > "$T/s0" && cp "$T/s0" "$UA_ROOT/proc/asound/card2/stream0"
    json
    check "formats without SPECIAL" is "$(field device.formats)" '"S32_LE DSD_U32_BE"'
    check "not 16-bit" is "$(field device.sixteenBit)" false
}
test_on_lg_chosen_without_16bit() {
    feeds_c2
    dac_no16 S32_LE
    run output lg
    run on
    check "LG's output, as chosen" test -f "$(DATA)/added"
    check "not copying" test ! -f "$(DATA)/copying"
    run status
    check "status points to the copy" has "output copy"
}
test_plug_16bit_stays_lg() {
    feeds_c2
    run on
    usb_dac
    UA_AUTO_SYNC=1 run sound-event tv_speaker usb_speaker
    check "not copying" test ! -f "$(DATA)/copying"
    json
    check "json 16-bit" is "$(field device.sixteenBit)" true
}
test_copy_switch_from_lg() {
    feeds_c2
    run on
    check "LG on" live_is_ours
    run output copy
    check "exit 0" is "$RC" 0
    check "LG's flag taken out" live_is_stock
    check "override clean" db_clean
    check "copying" test -f "$(DATA)/copying"
    check "added gone" test ! -e "$(DATA)/added"
    check "hook stays" test -x "$(HOOK)"
}
test_copy_switch_to_lg() {
    feeds_c2
    run output copy
    run on
    run output lg
    check "exit 0" is "$RC" 0
    check "LG on" live_is_ours
    check "copying gone" test ! -e "$(DATA)/copying"
    json
    check "output lg" is "$(field output)" '"lg"'
}
test_copy_off() {
    old_tv
    run on
    : > "$UA_ROOT/.luna.log"
    run off
    check "exit 0" is "$RC" 0
    check "says off" has "USB sound is off"
    check "hook gone" test ! -e "$(HOOK)"
    check "state gone" test ! -e "$(DATA)"
    check "configd not asked" not_called service.config
}
test_copy_restart_apply() {
    old_tv
    run on
    rm -rf "$UA_ROOT/tmp/usb-audio"
    : > "$UA_ROOT/.luna.log"
    run_data apply
    check "exit 0" is "$RC" 0
    check "last apply" grep -q " on (speakers + USB)" "$(DATA)/last-apply"
    check "configd not asked" not_called service.config
}
test_copy_uninstall() {
    old_tv
    app_install
    run_app on
    check "on" test -f "$(DATA)/copying"
    rm -rf "$UA_ROOT$APPD/org.ohmybahgosh.usbaudio"
    run_data apply
    check "exit 0" is "$RC" 0
    check "hook gone" test ! -e "$(HOOK)"
    check "state gone" test ! -e "$(DATA)"
}
test_copy_engine_alsaloop() {
    old_tv
    run on
    usb_dac
    FAKE_COPY_SECS=6 copy_run_once
    check "alsaloop ran" eval "audio_log | grep -q '^alsaloop -C plughw:0,12 -P ua_play -f S16_LE -r 48000 -c 2 -t 100000 -S 5'"
    check "through its own ALSA config" grep -q 'tmp/usb-audio/asound.conf' "$UA_ROOT/.alsa-config-used"
    check "hardware volume, no softvol" eval "! grep -q softvol '$UA_ROOT/tmp/usb-audio/asound.conf'"
    check "faded in from 0" eval "audio_log | grep -q 'sset PCM 0%'"
    check "volume 30%" eval "audio_log | grep -q 'sset PCM -- -28.0dB'"
    check "no pipe" eval "! audio_log | grep -q '^aplay'"
    check "state playing" grep -q "playing card=2 feed=0,12 engine=alsaloop format=S16_LE delay=100 channels=stereo volume=hardware follow=off" "$UA_ROOT/tmp/usb-audio/copy.state"
}
test_copy_engine_falls_back() {
    old_tv
    run on
    usb_dac
    FAKE_ALSALOOP_FAIL=1 copy_run_once
    check "marked for the pipe" test -f "$UA_ROOT/tmp/usb-audio/copy.pipe"
    check "logged" grep -q copy-engine "$(DATA)/log"
    : > "$UA_ROOT/.audio.log"
    FAKE_COPY_SECS=1 copy_run_once
    check "aplay ran" eval "audio_log | grep -q '^aplay -D ua_play -t raw -f S16_LE'"
    check "arecord ran" eval "audio_log | grep -q '^arecord -q -D plughw:0,12 -t raw'"
    check "no alsaloop" eval "! audio_log | grep -q '^alsaloop'"
}
test_copy_waits_without_device() {
    old_tv
    run on
    copy_run_once
    check "waiting" grep -q " waiting" "$UA_ROOT/tmp/usb-audio/copy.state"
    check "nothing played" eval "! audio_log | grep -q -E '^(alsaloop|aplay)'"
}
test_copy_find_feed() {
    old_tv
    run on
    echo 0,10 > "$UA_ROOT/.feeds-live"
    run find-feed
    check "exit 0" is "$RC" 0
    check "says feed" has "hw:0,10"
    check "saved" grep -qx "feed=0,10" "$(DATA)/copy.conf"
    json
    check "feed used" is "$(field copy.feed)" '"0,10"'
    check "feed found" is "$(field copy.feedFound)" true
}
test_copy_find_feed_skips_slow() {
    old_tv
    run on
    printf '0,12\n0,13\n' > "$UA_ROOT/.feeds-live"
    echo 0,12 > "$UA_ROOT/.feeds-slow"
    UA_FEED_SLOW_CS=50 run find-feed
    check "exit 0" is "$RC" 0
    check "says skipped" has "skipped: hw:0,12"
    check "picked the full speed one" grep -qx "feed=0,13" "$(DATA)/copy.conf"
}
# A feed whose position stops moving while the copy runs
stall_feed() {
    mkdir -p "$UA_ROOT/proc/asound/card0/pcm$1c/sub0"
    printf 'state: RUNNING\nhw_ptr      : 4096\nappl_ptr    : 4096\n' > "$UA_ROOT/proc/asound/card0/pcm$1c/sub0/status"
}
test_copy_feed_stall_switches() {
    old_tv
    run on
    usb_dac
    stall_feed 12
    FAKE_COPY_SECS=10 copy_run_once
    check "marked slow" grep -qx "0,12" "$UA_ROOT/tmp/usb-audio/feed.slow"
    check "logged" grep -q "feed-slow hw:0,12" "$(DATA)/log"
    : > "$UA_ROOT/.audio.log"
    FAKE_COPY_SECS=4 copy_run_once
    check "next feed" eval "audio_log | grep -q 'plughw:0,13'"
}
test_copy_feed_fast_switches() {
    old_tv
    run on
    usb_dac
    stall_feed 12
    # hw_ptr moves 100000 frames a second: double speed
    ( _x=4096; while [ -d "$UA_ROOT/proc" ]; do _x=$((_x + 100000)); printf 'state: RUNNING\nhw_ptr      : %s\n' "$_x" > "$UA_ROOT/proc/asound/card0/pcm12c/sub0/status.n"; mv "$UA_ROOT/proc/asound/card0/pcm12c/sub0/status.n" "$UA_ROOT/proc/asound/card0/pcm12c/sub0/status"; sleep 1; done ) &
    _fpid=$!
    FAKE_COPY_SECS=16 copy_run_once
    kill "$_fpid" 2>/dev/null
    check "marked" grep -qx "0,12" "$UA_ROOT/tmp/usb-audio/feed.slow"
    check "logged fast" grep -q "feed-fast hw:0,12" "$(DATA)/log"
}
test_copy_find_feed_silent() {
    old_tv
    run find-feed
    check "fails" test "$RC" != 0
    check "says play something" has "Play something"
    check "nothing saved" eval "! grep -q '^feed=' '$(DATA)/copy.conf' 2>/dev/null"
}
test_copy_volume_curve() {
    old_tv
    run on
    usb_dac
    # Each 10% is 4 dB on a control that reports dB, not 10% of its raw steps
    run volume 30
    check "30% is -28 dB" eval "audio_log | grep -q -- 'sset PCM -- -28.0dB'"
    run volume 90
    check "90% is -4 dB" eval "audio_log | grep -q -- 'sset PCM -- -4.0dB'"
    run volume 0
    check "0% is its lowest" eval "audio_log | grep 'sset PCM' | tail -n 1 | grep -q ' 0%'"
}
test_copy_volume() {
    old_tv
    run on
    usb_dac
    run volume 55
    check "exit 0" is "$RC" 0
    check "says 55" has "55%"
    check "saved per device" grep -qx "vol_1b3f_2008=55" "$(DATA)/copy.conf"
    check "amixer set" eval "audio_log | grep -q 'sset PCM -- -18.0dB'"
    run set volcap 40
    run volume 90
    check "capped" has "40%"
    json
    check "json volume" is "$(field copy.volume)" 40
}
test_copy_volume_software() {
    old_tv
    run on
    usb_dac nomixer
    run volume 50
    check "exit 0" is "$RC" 0
    check "saved" grep -qx "vol_1b3f_2008=50" "$(DATA)/copy.conf"
    FAKE_COPY_SECS=6 copy_run_once
    check "softvol in the config" grep -q 'type softvol' "$UA_ROOT/tmp/usb-audio/asound.conf"
    check "on the USB card" grep -q 'card 2' "$UA_ROOT/tmp/usb-audio/asound.conf"
    check "warmed up first" test -f "$UA_ROOT/.softvol"
    check "to 0, then 50" eval "audio_log | grep -q \"sset USB Audio Copy 0%\" && audio_log | grep -q \"sset USB Audio Copy 50%\""
    check "state says software" grep -q "volume=software" "$UA_ROOT/tmp/usb-audio/copy.state"
    json
    check "json volume" is "$(field copy.volume)" 50
    check "json kind" is "$(field copy.volumeKind)" '"software"'
    check "json control" is "$(field copy.volumeControl)" true
}
test_copy_channels() {
    old_tv
    run on
    usb_dac
    run set channels swap
    check "saved per device" grep -qx "chan_1b3f_2008=swap" "$(DATA)/copy.conf"
    FAKE_COPY_SECS=6 copy_run_once
    check "swapped" grep -q 'ttable { 0 { 1 1 } 1 { 0 1 } }' "$UA_ROOT/tmp/usb-audio/asound.conf"
    run set channels mono
    FAKE_COPY_SECS=6 copy_run_once
    check "mono" grep -q 'ttable { 0 { 0 0.5 1 0.5 } 1 { 0 0.5 1 0.5 } }' "$UA_ROOT/tmp/usb-audio/asound.conf"
    run set channels sideways
    check "refused" test "$RC" != 0
    json
    check "json channels" is "$(field copy.channels)" '"mono"'
}
test_copy_follow_tv() {
    old_tv
    run on
    usb_dac
    run volume 30
    echo 12 > "$UA_ROOT/.tv-volume"
    printf '{"volumeStatus":{"volume":15,"muteStatus":false}}\n{"volumeStatus":{"volume":15,"muteStatus":true}}\n' > "$UA_ROOT/.tv-volume-events"
    run set follow on
    run volume 70
    check "volume refused while following" test "$RC" != 0
    FAKE_COPY_SECS=6 copy_run_once
    check "subscribed to master" called "master/getVolume"
    # 30% is -28 dB (the nearest step, -28.5); 3 TV steps up at 2 dB each is -22.5 dB
    check "moves in dB from its own level" eval "audio_log | grep -q -- 'sset PCM -- -22.5dB'"
    check "mute is 0" eval "audio_log | grep 'sset PCM' | tail -n 1 | grep -q ' 0%'"
    run set followstep 4
    run set followstep 9
    check "step range" test "$RC" != 0
    run set follow off
    json
    check "json follow off" is "$(field copy.follow)" false
    check "json step" is "$(field copy.followStep)" 4
}
test_copy_follow_old_tv() {
    old_tv
    : > "$UA_ROOT/.tv-old"
    run on
    usb_dac
    run set follow on
    FAKE_COPY_SECS=6 copy_run_once
    check "falls back to com.webos.audio" called "com.webos.audio/getVolume"
}
test_copy_follow_capped() {
    old_tv
    run on
    usb_dac
    run volume 30
    echo 10 > "$UA_ROOT/.tv-volume"
    printf '{"volumeStatus":{"volume":40,"muteStatus":false}}\n' > "$UA_ROOT/.tv-volume-events"
    run set follow on
    run set volcap 60
    FAKE_COPY_SECS=6 copy_run_once
    check "capped at 60" eval "audio_log | grep -q 'sset PCM -- -16.0dB'"
    check "never above" eval "audio_log | grep 'sset PCM' | tail -n 1 | grep -q -- '-16.0dB'"
}
# The copier, as the app ships it
with_copier() { export UA_UACOPY="$HERE/fakebin/uacopy"; }
test_copy_uacopy_engine() {
    old_tv
    with_copier
    run on
    usb_dac
    FAKE_COPY_SECS=6 copy_run_once
    check "copier ran" eval "audio_log | grep -q 'uacopy -C 0,12 -P 2,0 -c .*uacopy.conf -s .*uacopy.status -d 100'"
    check "alsaloop not used" eval "! audio_log | grep -q '^alsaloop'"
    check "settings written" eval "audio_log | grep -q 'uacopy.conf eq=flat'"
    check "state says uacopy" grep -q "engine=uacopy" "$UA_ROOT/tmp/usb-audio/copy.state"
}
test_copy_uacopy_settings() {
    old_tv
    with_copier
    run on
    usb_dac
    run set eq voice
    check "eq ok" is "$RC" 0
    run set boost 6
    run set balance -20
    run set night on
    run set channels mono
    FAKE_COPY_SECS=3 copy_run_once
    for _l in eq=voice boost=6 balance=-20 night=on channels=mono; do
        check "conf $_l" eval "audio_log | grep -q 'uacopy.conf $_l'"
    done
    check "kept for the device" grep -qx "eq_1b3f_2008=voice" "$(DATA)/copy.conf"
    run set eq loud
    check "bad preset refused" test "$RC" != 0
    run set boost 13
    check "boost range" test "$RC" != 0
    run set balance 101
    check "balance range" test "$RC" != 0
    json
    check "json eq" is "$(field copy.eq)" '"voice"'
    check "json boost" is "$(field copy.boost)" 6
    check "json balance" is "$(field copy.balance)" -20
    check "json night" is "$(field copy.night)" true
    check "json copier" is "$(field copy.copier)" true
}
test_copy_uacopy_custom_eq() {
    old_tv
    with_copier
    run on
    usb_dac
    run set bands 'PK:1000:3:1,LS:100:-2.5:0.7'
    check "bands ok" is "$RC" 0
    check "eq is custom" grep -qx "eq_1b3f_2008=custom" "$(DATA)/copy.conf"
    run set bands 'XX:1000:3:1'
    check "bad type refused" test "$RC" != 0
    run set bands 'PK:1000:30:1'
    check "gain range" test "$RC" != 0
    run set bands 'PK:1000:3:1;reboot'
    check "junk refused" test "$RC" != 0
    run set eqfile relative.txt
    check "relative path refused" test "$RC" != 0
    printf 'Preamp: -4.1 dB\nFilter 1: ON PK Fc 100 Hz Gain 3 dB Q 0.7\n' > "$T/ParametricEQ.txt"
    run set eqfile "$T/ParametricEQ.txt"
    check "eqfile ok" is "$RC" 0
    FAKE_COPY_SECS=3 copy_run_once
    check "conf has the file" eval "audio_log | grep -q 'uacopy.conf eqfile=$T/ParametricEQ.txt'"
    check "and the bands" eval "audio_log | grep -q 'uacopy.conf bands=PK:1000:3:1,LS:100:-2.5:0.7'"
}
test_copy_uacopy_stall() {
    old_tv
    with_copier
    run on
    usb_dac
    FAKE_UACOPY_EXIT=3 copy_run_once
    check "feed marked slow" grep -qx "0,12" "$UA_ROOT/tmp/usb-audio/feed.slow"
    : > "$UA_ROOT/.audio.log"
    FAKE_COPY_SECS=3 copy_run_once
    check "next feed" eval "audio_log | grep -q 'uacopy -C 0,13'"
}
test_copy_uacopy_cant_open() {
    old_tv
    with_copier
    run on
    usb_dac
    FAKE_UACOPY_EXIT=2 copy_run_once
    check "noted" test -e "$UA_ROOT/tmp/usb-audio/copy.nouacopy"
    check "logged" grep -q "copy-engine the copier couldn't open" "$(DATA)/log"
    : > "$UA_ROOT/.audio.log"
    FAKE_COPY_SECS=3 copy_run_once
    check "alsaloop now" eval "audio_log | grep -q '^alsaloop'"
}
test_copy_uacopy_soft_volume() {
    old_tv
    with_copier
    run on
    usb_dac nomixer
    run volume 50
    : > "$UA_ROOT/.audio.log"
    FAKE_COPY_SECS=4 copy_run_once
    check "starts muted" eval "audio_log | grep -q 'uacopy.conf vol=mute'"
    check "fades to 50% (-20 dB)" eval "audio_log | grep -q 'uacopy.conf vol=-20.0'"
    check "no softvol" eval "! audio_log | grep -q 'USB Audio Copy'"
}
test_copy_measure() {
    old_tv
    with_copier
    run on
    run measure
    check "exit 0" is "$RC" 0
    check "every feed" has "== hw:0,13"
    check "speed" has "frames_per_second 48000"
    run measure 0,12
    check "one feed" lacks "== hw:0,13"
    run measure 'x;y'
    check "bad feed refused" test "$RC" != 0
    unset UA_UACOPY
    run measure
    check "no copier" has "no copier"
}
test_usbonly_quiets_and_restores() {
    old_tv
    with_copier
    echo external_arc > "$UA_ROOT/.sound"
    echo 12 > "$UA_ROOT/.tv-volume"
    run on
    run set usbonly on
    check "set ok" is "$RC" 0
    check "untouched without a device" is "$(cat "$UA_ROOT/.tv-volume")" 12
    usb_dac
    FAKE_COPY_SECS=3 copy_run_once
    check "TV at 0" is "$(cat "$UA_ROOT/.tv-volume")" 0
    check "not muted" test ! -e "$UA_ROOT/.tv-muted"
    check "Sound Out unchanged" is "$(cat "$UA_ROOT/.sound")" external_arc
    json
    check "json usbOnly" is "$(field copy.usbOnly)" true
    check "json active" is "$(field copy.usbOnlyActive)" true
    rm -rf "$UA_ROOT/proc/asound/card2"
    copy_run_once
    check "volume back when unplugged" is "$(cat "$UA_ROOT/.tv-volume")" 12
    check "nothing remembered" test ! -f "$(DATA)/usbonly-prev"
}
test_usbonly_headphone_on_webos26() {
    old_tv
    with_copier
    : > "$UA_ROOT/.has-headphone"
    echo external_arc > "$UA_ROOT/.sound"
    echo 12 > "$UA_ROOT/.tv-volume"
    run on
    run set usbonly on
    usb_dac
    FAKE_COPY_SECS=3 copy_run_once
    check "Sound Out headphone" is "$(cat "$UA_ROOT/.sound")" headphone
    check "TV volume untouched" is "$(cat "$UA_ROOT/.tv-volume")" 12
    check "remembered" is "$(cat "$(DATA)/usbonly-prev")" "out external_arc"
    rm -rf "$UA_ROOT/proc/asound/card2"
    copy_run_once
    check "back to the soundbar" is "$(cat "$UA_ROOT/.sound")" external_arc
    check "nothing remembered" test ! -f "$(DATA)/usbonly-prev"
}
test_usbonly_headphone_reverted() {
    old_tv
    with_copier
    : > "$UA_ROOT/.has-headphone"
    : > "$UA_ROOT/.headphone-reverts"
    echo external_arc > "$UA_ROOT/.sound"
    echo 12 > "$UA_ROOT/.tv-volume"
    run on
    run set usbonly on
    usb_dac
    FAKE_COPY_SECS=3 copy_run_once
    check "Sound Out as LG left it" is "$(cat "$UA_ROOT/.sound")" external_arc
    check "TV at 0 instead" is "$(cat "$UA_ROOT/.tv-volume")" 0
    run set usbonly off
    check "volume back" is "$(cat "$UA_ROOT/.tv-volume")" 12
}
test_usbonly_headphone_user_picks_output() {
    old_tv
    with_copier
    : > "$UA_ROOT/.has-headphone"
    echo external_arc > "$UA_ROOT/.sound"
    run on
    run set usbonly on
    usb_dac
    FAKE_COPY_SECS=3 copy_run_once
    # the user picks TV Speaker in the menu: that stays
    echo tv_speaker > "$UA_ROOT/.sound"
    run set usbonly off
    check "the user's choice stays" is "$(cat "$UA_ROOT/.sound")" tv_speaker
}
test_usbonly_keeps_a_new_volume() {
    old_tv
    with_copier
    echo 12 > "$UA_ROOT/.tv-volume"
    run on
    run set usbonly on
    usb_dac
    FAKE_COPY_SECS=3 copy_run_once
    echo 4 > "$UA_ROOT/.tv-volume"
    run set usbonly off
    check "the volume set since stays" is "$(cat "$UA_ROOT/.tv-volume")" 4
}
test_usbonly_off_and_uninstall() {
    old_tv
    with_copier
    echo 12 > "$UA_ROOT/.tv-volume"
    run on
    run set usbonly on
    usb_dac
    FAKE_COPY_SECS=3 copy_run_once
    check "at 0" is "$(cat "$UA_ROOT/.tv-volume")" 0
    run set usbonly off
    check "back" is "$(cat "$UA_ROOT/.tv-volume")" 12
    run set usbonly on
    check "at 0 again while plugged" is "$(cat "$UA_ROOT/.tv-volume")" 0
    run off
    check "off puts it back" is "$(cat "$UA_ROOT/.tv-volume")" 12
}
test_usbonly_follow_keeps_level() {
    old_tv
    with_copier
    echo 12 > "$UA_ROOT/.tv-volume"
    run on
    usb_dac
    run volume 30
    run set follow on
    run set usbonly on
    : > "$UA_ROOT/.audio.log"
    printf '{"volumeStatus":{"volume":0,"muteStatus":false}}\n{"volumeStatus":{"volume":13,"muteStatus":false}}\n' > "$UA_ROOT/.tv-volume-events"
    FAKE_COPY_SECS=6 copy_run_once
    # the copier starts the device at 0 and ramps up: only the last one counts
    check "USB device not dropped" eval "audio_log | grep 'sset PCM' | tail -n 1 | grep -q 'dB'"
    check "followed from 12 to 13" eval "audio_log | grep 'sset PCM' | tail -n 1 | grep -q -- '-26.5dB'"
    check "not pulled down by the 0" eval "! audio_log | grep -q 'sset PCM -- -[4-9][0-9]'"
}
test_copy_heals() {
    old_tv
    run on
    usb_dac
    run set engine pipe
    FAKE_UNDERRUNS=5 FAKE_COPY_SECS=6 copy_run_once
    check "delay raised for this device" grep -qx "delay_1b3f_2008=140" "$(DATA)/copy.conf"
    check "logged" grep -q "copy-healed 100 -> 140 ms" "$(DATA)/log"
    check "counted" test -s "$UA_ROOT/tmp/usb-audio/copy.healed"
    : > "$UA_ROOT/.audio.log"
    FAKE_COPY_SECS=6 copy_run_once
    check "next run uses it" eval "audio_log | grep -q -- '--buffer-time=140000'"
    json
    check "json delay is the device's" is "$(field copy.delay)" 140
    check "json healed" is "$(field copy.healed)" 1
}
test_copy_heal_stops_at_max() {
    old_tv
    run on
    usb_dac
    run set engine pipe
    run set delay 400
    FAKE_UNDERRUNS=9 FAKE_COPY_SECS=6 copy_run_once
    check "not above 400" grep -qx "delay_1b3f_2008=400" "$(DATA)/copy.conf"
    check "no heal logged" eval "! grep -q copy-healed '$(DATA)/log'"
}
test_copy_settings() {
    old_tv
    run set delay 5
    check "delay too low refused" test "$RC" != 0
    run set delay 250
    check "delay ok" is "$RC" 0
    run set format S24_LE
    check "format refused" test "$RC" != 0
    run set format S32_LE
    check "format ok" is "$RC" 0
    run set feed 'x;rm'
    check "feed refused" test "$RC" != 0
    run set nosuch 1
    check "unknown refused" test "$RC" != 0
    json
    check "delay" is "$(field copy.delay)" 250
    check "format" is "$(field copy.format)" '"S32_LE"'
    run on
    usb_dac
    FAKE_COPY_SECS=4 copy_run_once
    check "used" eval "audio_log | grep -q -- '-f S32_LE -r 48000 -c 2 -t 250000'"
}
test_copy_conf_not_run() {
    old_tv
    mkdir -p "$(DATA)"
    # shellcheck disable=SC2016 # the literal text
    printf 'delay=$(touch %s/pwned)\nformat=`touch %s/pwned`\n' "$T" "$T" > "$(DATA)/copy.conf"
    json
    check "not run" test ! -e "$T/pwned"
    check "delay default" is "$(field copy.delay)" 100
}
test_copy_never_killall() {
    check "no killall" eval "! grep -n 'killall' '$ROOT/usb-audio.sh'"
}

test_alsa_session_guards_native_and_copy() {
    mkdir -p "$UA_ROOT/tmp/ua-alsa/session"
    run on
    check "native on refused" is "$RC" 1
    run output copy
    check "copy output refused" is "$RC" 1
    run off
    check "ordinary off refused" is "$RC" 1
    rmdir "$UA_ROOT/tmp/ua-alsa/session"
    mkdir -p "$UA_ROOT/run/ua-alsa-session"
    run off
    check "ordinary off refused for legacy session" is "$RC" 1
    check "stock list preserved" live_is_stock
    check "no hook created" test ! -e "$UA_ROOT/var/lib/webosbrew/init.d/50-usb-audio"
}

test_alsa_app_command_guards() {
    json
    check "compatibility disabled" is "$(field alsaCompatibility.state)" '"disabled"'
    run on --alsa A7P 2
    check "activation requires restart consent" is "$RC" 1
    check "no state folder" test ! -e "$(DATA)"
    mkdir -p "$(DATA)" "$UA_ROOT/tmp/ua-alsa/session" "$(dirname "$(HOOK)")"
    printf 'unreadable owner record\n' > "$(DATA)/alsa-compat"
    printf 'org.ohmybahgosh.usbaudio\nssh\n' > "$(DATA)/owners"
    : > "$(HOOK)"
    plug
    json
    check "reports uncertain ownership" is "$(field alsaCompatibility.state)" '"recovery-needed"'
    run on --owner app.tivibro.tv
    check "blocks another owner" is "$RC" 1
    run off
    check "Off requires restart consent" has 'off --accept-audio-restarts'
    run use
    check "use refuses unverified compatibility" has 'recover it before selecting USB'
    run output copy
    check "copy cannot take over" is "$RC" 1
    run apply
    check "apply avoids raw native fallback" live_is_stock
    check "apply retains recovery record" test -f "$(DATA)/alsa-compat"
    check "apply retains the installed hook" test -f "$(HOOK)"
    check "apply does not prune owners" test "$(wc -l < "$(DATA)/owners")" -eq 2
    check "Sound Out untouched" is "$(sound)" tv_speaker_external_arc
}

test_alsa_output_choice() {
    alsa_playback_fixture
    run output alsa
    check "preference saved without enabling USB" is "$RC" 0
    json
    check "preferred backend is ALSA" is "$(field outputChoice)" '"alsa"'
    check "ALSA is still disabled" is "$(field alsaCompatibility.state)" '"disabled"'
    run on
    check "bare On requires restart consent" has 'needs explicit audio restart consent'
    check "bare On keeps native USB off" sp_off_now
    run on --alsa --accept-audio-restarts
    check "native-compatible endpoint uses ordinary On" is "$RC" 0
    check "native bypass never queries systemd" test ! -e "$UA_ROOT/.systemctl"
    run output alsa
    check "ALSA selection cannot take over an owner" is "$RC" 1
    run off
    check "native bypass uses ordinary Off" is "$RC" 0
    run output lg
    run output auto
    json
    check "Automatic clears the output preference" is "$(field outputChoice)" '""'
}

test_alsa_packaged_recovery() {
    alsa_profile_fixture
    alsa_profile_mount bound org.ohmybahgosh.usbaudio
    _store="$UA_ROOT/var/lib/webosbrew/usb-audio-alsa"
    mkdir "$_store/alsa" "$UA_ROOT/home" "$UA_ROOT/home/root"
    cp "$ROOT/usb-audio.sh" "$ROOT/ua.js" "$_store/"
    cp "$ROOT/alsa/session.sh" "$ROOT/alsa/compat.sh" "$_store/alsa/"
    ln -s "$UA_ROOT/tmp/ua-alsa/session/override.$profile_nonce.conf" "$UA_ROOT/home/root/.asoundrc"
    run_profile_helper hook_write /var/lib/webosbrew/usb-audio-alsa/usb-audio.sh /var/lib/webosbrew/usb-audio-alsa/boot.log
    check "recovery hook created" is "$RC" 0
    app_install
    release 9.9.9
    run update-check
    check "signed update is available" has '"newer":true'
    run_app update-install
    check "installed app requires Off before updating" has 'alsa-off-required'
    run_app update-run
    check "detached update also stops with pending recovery" is "$RC" 1
    check "detached update reports Off requirement" eval "upd_state | grep -q alsa-off-required"
    check "installer was never called" not_called "hbchannel.service/install"
    printf 'true\n' > "$UA_ROOT/.sp-state"
    # A legacy peer replaced the shared script, then last-owner cleanup
    # removed the whole shared tree. The installed app was also removed.
    printf 'VERSION="1.3.0"\n' > "$(DATA)/usb-audio.sh"
    rm -r "$(DATA)" "$UA_ROOT$APPD/org.ohmybahgosh.usbaudio"
    OUT=$($SH "$_store/usb-audio.sh" apply 2>&1); RC=$?
    check "same boot leaves the record for explicit Off" has 'needs explicit Off'
    check "same boot preserves the link" test -L "$UA_ROOT/home/root/.asoundrc"
    "$UA_UMOUNT" -l "$profile_dst"
    "$UA_UMOUNT" -l "$profile_ram"
    printf 'false\n' > "$UA_ROOT/.sp-state"
    alsa_profile_reboot
    OUT=$($SH "$_store/usb-audio.sh" apply 2>&1); RC=$?
    check "pinned recovery copy reconciles after reboot" is "$RC" 0
    check "owned dangling link removed" test ! -L "$UA_ROOT/home/root/.asoundrc"
    check "owned hook removed" test ! -e "$(HOOK)"
    check "pinned copy removed after recovery" test ! -e "$_store"
    check "native flag and mounts restored" sp_off_now
    check "no mounts remain" no_mounts
    check "deliberate Sound Out retained" is "$(sound)" tv_speaker_external_arc
}

test_alsa_packaged_pinned_off() {
    alsa_profile_fixture
    _store="$UA_ROOT/var/lib/webosbrew/usb-audio-alsa"
    mkdir -m 700 "$_store"
    mkdir -m 700 "$_store/alsa"
    # The installed copy has the entry point, but no matching local ALSA assets.
    app_install
    cp "$ROOT/ua.js" "$_store/"
    cp "$ROOT/alsa/session.sh" "$ROOT/alsa/compat.sh" "$_store/alsa/"
    cat > "$_store/usb-audio.sh" <<'EOF'
#!/bin/sh
printf 'pinned %s\n' "$*"
EOF
    printf 'nonce %s native ssh external_arc\n' "$profile_boot" > "$_store/record"
    run_app off --accept-audio-restarts
    check "installed entry point delegates to complete pinned copy" has 'pinned off --accept-audio-restarts'
    mv "$_store/alsa/session.sh" "$_store/untrusted"
    ln -s "$_store/untrusted" "$_store/alsa/session.sh"
    run_app off --accept-audio-restarts
    check "installed entry point refuses linked recovery assets" lacks 'pinned off'
    check "unsafe copy cannot clear recovery" test -f "$_store/record"
}

test_alsa_legacy_boot_recovery() {
    alsa_profile_fixture
    _store="$UA_ROOT/var/lib/webosbrew/usb-audio-alsa"
    mkdir -p "$_store/alsa" "$UA_ROOT/home/root"
    chmod 700 "$_store" "$_store/alsa"
    cat > "$_store/usb-audio.sh" <<'EOF'
#!/bin/sh
echo 'old pinned copy ran'
exit 1
EOF
    cp "$ROOT/ua.js" "$_store/"
    cp "$ROOT/alsa/session.sh" "$ROOT/alsa/compat.sh" "$_store/alsa/"
    printf '%s %s ready ssh external_arc\n' "$profile_nonce" "$(cat "$UA_ROOT/proc/sys/kernel/random/boot_id")" > "$_store/record"
    chmod 600 "$_store/record"
    printf 'A7P 1234:5678 external_arc\n' > "$_store/startup"
    chmod 600 "$_store/startup"
    printf '22222222-2222-2222-2222-222222222222\n' > "$UA_ROOT/proc/sys/kernel/random/uuid"
    ln -s "$UA_ROOT/tmp/ua-alsa/session/override.$profile_nonce.conf" "$UA_ROOT/home/root/.asoundrc"
    mkdir -p "$(DATA)"
    printf 'ssh\n' > "$(DATA)/owners"
    printf '1\n' > "$(DATA)/added"
    run_profile_helper hook_write /var/lib/webosbrew/usb-audio-alsa/usb-audio.sh /var/lib/webosbrew/usb-audio-alsa/boot.log
    printf 'true\n' > "$UA_ROOT/.sp-state"
    run off --accept-audio-restarts
    check "current Off points legacy installs to a compatible checkout" has 'compatible development checkout'
    check "does not hand legacy Off to old pinned code" lacks 'old pinned copy ran'
    check "legacy link retained" test -L "$UA_ROOT/home/root/.asoundrc"
    check "legacy consent and record retained" test -f "$_store/startup"
    check "legacy hook retained" test -f "$(HOOK)"
    check "Sound Out retained" is "$(sound)" tv_speaker_external_arc
}

alsa_playback_fixture() {
    setup26
    ln -s /proc/uptime "$UA_ROOT/proc/uptime"
    plug
    _usb="$UA_ROOT/sys/devices/usb/1-1:1.0"
    mkdir -p "$_usb" "$UA_ROOT/sys/bus/usb" "$UA_ROOT/sys/class/sound/card2" "$T/bin"
    ln -s "$_usb" "$UA_ROOT/sys/class/sound/card2/device"
    ln -s "$UA_ROOT/sys/bus/usb" "$_usb/subsystem"
    printf 'DEVTYPE=usb_interface\n' > "$_usb/uevent"
    printf 'A7P\n' > "$UA_ROOT/proc/asound/card2/id"
    printf '1\n' > "$_usb/../busnum"
    printf '2\n' > "$_usb/../devnum"
    printf 'Playback:\n  Interface 1\n    Altset 1\n    Format: S16_LE\n    Channels: 2\n    Rates: 44100, 48000\n' > "$UA_ROOT/proc/asound/card2/stream0"
    cat > "$T/bin/systemctl" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$UA_ROOT/.systemctl"
exit 1
EOF
    chmod +x "$T/bin/systemctl"
    export PATH="$T/bin:$PATH"
}

test_alsa_native_passthrough() {
    alsa_playback_fixture
    printf ' 3 [Input         ]: USB-Audio - USB Microphone\n' >> "$UA_ROOT/proc/asound/cards"
    mkdir -p "$UA_ROOT/proc/asound/card3/pcm0c/sub0"
    mkdir -p "$(DATA)"
    printf 'app.tivibro.tv\n' > "$(DATA)/owners"
    run on --alsa --accept-audio-restarts
    check "another owner blocks a backend change" has "Turn off the active USB Audio backend"
    check "the shared owner remains" grep -Fxq app.tivibro.tv "$(DATA)/owners"
    rm "$(DATA)/owners"
    rmdir "$(DATA)"
    run on --alsa --accept-audio-restarts
    check "native-capable card uses stock Native LG" is "$RC" 0
    check "stock native flag enabled" sp_on_now
    check "no ALSA config link" test ! -L "$UA_ROOT/home/root/.asoundrc"
    check "no persistent ALSA ownership" test ! -e "$(DATA)/alsa-compat"
    check "no ALSA runtime" test ! -e "$UA_ROOT/tmp/ua-alsa"
    check "no service calls or restarts" test ! -e "$UA_ROOT/.systemctl"
    check "no copier" test ! -e "$(DATA)/copying"
}

test_alsa_ambiguous_playback() {
    alsa_playback_fixture
    mkdir -p "$UA_ROOT/proc/asound/card2/pcm1p/sub0"
    run on --alsa --accept-audio-restarts
    check "ambiguous playback remains unselected" has "Connect exactly one USB playback endpoint"
    rmdir "$UA_ROOT/proc/asound/card2/pcm1p/sub0" "$UA_ROOT/proc/asound/card2/pcm1p"
    printf ' 3 [Second        ]: USB-Audio - Second USB Headset\n' >> "$UA_ROOT/proc/asound/cards"
    mkdir -p "$UA_ROOT/proc/asound/card3/pcm0p/sub0"
    run on --alsa --accept-audio-restarts
    check "two playback cards remain unselected" has "Connect exactly one USB playback endpoint"
    check "stock native flag untouched" sp_off_now
    check "no persistent data" test ! -e "$(DATA)"
    check "no service calls or restarts" test ! -e "$UA_ROOT/.systemctl"
}

alsa_profile_fixture() {
    setup26
    printf '10.00 0.00\n' > "$UA_ROOT/proc/uptime"
    export PATH="$T/bin:$PATH"
    mkdir -p "$T/bin" "$UA_ROOT/proc/sys/kernel/random"
    # Model root-owned fixture files when CI runs as an unprivileged user.
    cat > "$T/bin/stat" <<'EOF'
#!/bin/sh
if [ "$1:$2" = "-c:%u %a" ]; then
    mode=$(command -p stat -c %a "$3") || exit 1
    printf '0 %s\n' "$mode"
else
    command -p stat "$@"
fi
EOF
    # Advance the test clock without making each readiness failure wait.
    cat > "$T/bin/sleep" <<'EOF'
#!/bin/sh
case "$1" in ''|*[!0-9]*) command -p sleep "$@"; exit $? ;; esac
read -r uptime _ < "$UA_ROOT/proc/uptime" || exit 1
printf '%s.00 0.00\n' "$(( ${uptime%%.*} + $1 ))" > "$UA_ROOT/proc/uptime"
EOF
    chmod +x "$T/bin/stat" "$T/bin/sleep"
    chmod 1777 "$UA_ROOT/tmp"
    printf 'tmpfs %s/tmp tmpfs rw 0 0\n' "$UA_ROOT" >> "$UA_ROOT/proc/mounts"
    profile_boot=g11111111111111111111111111111111
    profile_nonce=aabb1122aabb1122aabbaabb1122aabb
    profile_ram="$UA_ROOT/tmp/usb-audio/webos-profile"
    profile_dst="$UA_ROOT/var/webos-profile"
    profile_record="$UA_ROOT/var/lib/webosbrew/usb-audio-alsa/record"
    printf '00000000-0000-0000-0000-000000000001\n' > "$UA_ROOT/proc/sys/kernel/random/boot_id"
    mkdir -p "$profile_ram"
}

alsa_profile_mount() {
    mkdir -p "$(DATA)"
    mkdir -m 700 "$UA_ROOT/tmp/ua-alsa"
    printf '%s\n' "$profile_boot" > "$UA_ROOT/tmp/ua-alsa/generation"
    : > "$UA_ROOT/tmp/ua-alsa/lock"
    chmod 600 "$UA_ROOT/tmp/ua-alsa/generation" "$UA_ROOT/tmp/ua-alsa/lock"
    mkdir -m 700 "${profile_record%/*}"
    printf '%s %s native %s tv_speaker_external_arc\n' "$profile_nonce" "$profile_boot" "${2:-ssh}" > "$profile_record"
    chmod 600 "$profile_record"
    printf '%s\n' "${2:-ssh}" > "$(DATA)/owners"
    printf '1\n' > "$(DATA)/added"
    printf 'tv_speaker_external_arc\n' > "$(DATA)/prev-output"
    "$UA_MOUNT" -t tmpfs -o rw "usb-audio-profile-$profile_nonce" "$profile_ram"
    if [ "$1" = bound ]; then "$UA_MOUNT" -o bind "$profile_ram" "$profile_dst"; fi
}

alsa_profile_link() {
    _session="$UA_ROOT/tmp/ua-alsa/session"
    _override="$_session/override.$profile_nonce.conf"
    mkdir -p "$UA_ROOT/home/root"
    mkdir -m 700 "$_session"
    sh "$ROOT/alsa/compat.sh" config A7P "$_session/gate.conf" > "$_override"
    sh "$ROOT/alsa/compat.sh" disarm > "$_session/gate.conf"
    chmod 600 "$_override" "$_session/gate.conf"
    ln -s "$_override" "$UA_ROOT/home/root/.asoundrc"
}

test_alsa_armed_report() {
    alsa_profile_fixture
    alsa_profile_mount bound
    plug
    sed 's/S16_LE/S24_3LE/g' "$FIX/stream0-usb" > "$UA_ROOT/proc/asound/card2/stream0"
    printf 'true\n' > "$UA_ROOT/.sp-state"
    alsa_profile_link
    _output_id=11111111111111111111111111111111
    _pair_id=22222222222222222222222222222222
    sh "$ROOT/alsa/compat.sh" authorize "$_output_id" A7P > "$_session/gate.conf"
    printf 'A7P %s %s auto\n' "$_output_id" "$_pair_id" > "$_session/armed"
    chmod 600 "$_session/armed"
    cat > "$T/bin/systemctl" <<'EOF'
#!/bin/sh
case "$1:$2" in
    show:audiooutputd.service) printf 'MainPID=101\nInvocationID=11111111111111111111111111111111\n' ;;
    show:audiod.service) printf 'MainPID=102\nInvocationID=22222222222222222222222222222222\n' ;;
    *) exit 1 ;;
esac
printf 'ActiveState=active\n'
EOF
    chmod +x "$T/bin/systemctl"
    run report
    check "compatibility armed" has "ALSA compatibility: armed"
    check "no stock silence warning" lacks "so it stays silent there"
    check "nonce-tagged bind recognized" has "copy mounted: yes"
    check "native flag attributed to the copy" has "Live: true  LG's: false"
    rm "$_session/armed"
    run status
    check "recovery state shown" has "ALSA compatibility: recovery-needed"
    check "stock warning is retained when unarmed" has "so it stays silent there"
}

alsa_profile_reboot() {
    rm -r "$UA_ROOT/tmp/ua-alsa"
    printf '22222222-2222-2222-2222-222222222222\n' > "$UA_ROOT/proc/sys/kernel/random/uuid"
}

alsa_profile_finish_after_reboot() {
    alsa_profile_reboot
    run off --accept-audio-restarts
    check "off succeeds after reboot" is "$RC" 0
    check "recovery record cleared" test ! -e "$profile_record"
    check "stock audioRenderer verified" sp_off_now
    check "no profile mount remains" no_mounts
    check "stock profile files unchanged" sp_untouched
}

test_alsa_profile_activation_conflict() {
    alsa_profile_fixture
    "$UA_MOUNT" -t tmpfs -o rw usb-audio-profile "$profile_ram"
    run on --alsa --accept-audio-restarts
    check "untagged RAM mount prevents activation" has 'Existing systemprofile mounts'
    check "mount untouched" grep -Fq "usb-audio-profile $profile_ram " "$UA_ROOT/proc/mounts"
    check "no profile rescan" not_called debug/rescan
    check "no recovery record created" test ! -e "$profile_record"
}

test_alsa_profile_partial() {
    alsa_profile_fixture
    cp "$FIX/profile-propagated-paths" "$UA_ROOT/.profile-aliases"
    alsa_profile_mount "$1"
    if [ "$1" = ram ]; then
        check "15 propagated RAM aliases are present before binding" is "$(grep -c "usb-audio-profile-$profile_nonce" "$UA_ROOT/proc/self/mountinfo")" 16
        run_profile_helper sp_mount_layout "usb-audio-profile-$profile_nonce"
        check "recognizes the RAM-only stage" is "$OUT" ram
    fi
    run off --accept-audio-restarts
    check "clears the owned mount even when LIVE is already off" no_mounts
    check "rescans stock profile" called debug/rescan
    check "retains metadata until the service restart can be verified" test -f "$profile_record"
    check "blocked only by missing mock service stack" has 'audio services did not become ready'
    alsa_profile_finish_after_reboot
}

test_alsa_profile_rescan_failure() {
    alsa_profile_fixture
    alsa_profile_mount bound
    export FAKE_RESCAN_FAIL=1
    run off --accept-audio-restarts
    check "unmounts succeeded" no_mounts
    check "Off stops on a rejected rescan even when LIVE is already off" has 'Native USB restoration is incomplete'
    check "keeps recovery record" test -f "$profile_record"
    check "keeps native ownership" test -f "$(DATA)/added"
    unset FAKE_RESCAN_FAIL
    : > "$UA_ROOT/.luna.log"
    run off --accept-audio-restarts
    check "same-boot recovery retries the rescan with no bind left" called debug/rescan
    check "same-boot recovery proceeds to the checked restart" has 'audio services did not become ready'
    alsa_profile_finish_after_reboot
}

test_alsa_profile_flag_still_enabled() {
    alsa_profile_fixture
    alsa_profile_mount bound
    printf 'true\n' > "$UA_ROOT/.sp-state"
    export FAKE_RESCAN_IGNORED=1
    run off --accept-audio-restarts
    check "unmounts succeeded" no_mounts
    check "still-on live flag blocks Off" has 'Native USB restoration is incomplete'
    check "keeps recovery record" test -f "$profile_record"
}

test_alsa_profile_foreign_mount() {
    alsa_profile_fixture
    alsa_profile_mount bound
    printf 'foreign-profile %s tmpfs rw 0 0\n' "$profile_dst" >> "$UA_ROOT/proc/mounts"
    printf '100 1 0:78 / %s rw - tmpfs foreign-profile rw\n' "$profile_dst" >> "$UA_ROOT/proc/self/mountinfo"
    cp "$UA_ROOT/proc/mounts" "$T/profile.mounts"
    run off --accept-audio-restarts
    check "unknown stacked mount prevents cleanup" has 'Unexpected systemprofile mounts'
    check "mounts untouched" cmp -s "$T/profile.mounts" "$UA_ROOT/proc/mounts"
    check "no profile rescan" not_called debug/rescan
    check "keeps recovery record" test -f "$profile_record"
}

run_profile_helper() {
    sed '/^# -* main$/,$d' "$ROOT/usb-audio.sh" > "$T/profile-helpers"
    cat >> "$T/profile-helpers" <<'EOF'
# Use the real Off transaction and filesystem checks with fake audio services.
recover_profile() {
    mode
    alsa_load || return 1
    alsa_scope() { return 0; }
    alsa_quiet() { return 0; }
    alsa_running() {
        gen=$(alsa_boot_generation) || return 1
        if [ -f "$R/.audio-restarted" ]; then say "102 after $gen pair-after"
        else say "101 before $gen pair-before"; fi
    }
    alsa_service_identity() {
        if [ "$1" = "$alsa_unit" ]; then
            if [ -f "$R/.audio-restarted" ]; then say '102 after'; else say '101 before'; fi
        elif [ -f "$R/.audio-restarted" ]; then say '104 pair-after'; else say '103 pair-before'; fi
    }
    alsa_ctl() {
        [ "$1:$2:$3" = restart:audiooutputd.service:--no-block ] || return 1
        [ ! -e "$alsa_link" ] && [ ! -L "$alsa_link" ] &&
            [ "$(sp_mount_layout "$SP_SRC-$app_nonce")" = clear ] &&
            grep -Fxq '!ua_alsa_gate {}' "$ALSA_SESSION/gate.conf" || return 1
        : > "$R/.audio-restarted"
    }
    cmd_alsa_app off
}
EOF
    # shellcheck disable=SC2016 # The child shell uses the positional arguments.
    OUT=$($SH -c '. "$1"; shift; "$@"' "$ROOT/usb-audio.sh" "$T/profile-helpers" "$@" 2>&1)
    RC=$?
}

test_alsa_profile_propagated_activation() {
    alsa_profile_fixture
    cp "$FIX/profile-propagated-paths" "$UA_ROOT/.profile-aliases"
    run_profile_helper sp_on "usb-audio-profile-$profile_nonce"
    check "activation accepts propagated profile binds" is "$RC" 0
    check "all 20 mounts are present" is "$(grep -c "usb-audio-profile-$profile_nonce" "$UA_ROOT/proc/self/mountinfo")" 20
    check "rescan enables native USB" sp_on_now
    check "stock profile files unchanged" sp_untouched
}

test_alsa_profile_recover_propagated() {
    alsa_profile_fixture
    cp "$FIX/profile-propagated-paths" "$UA_ROOT/.profile-aliases"
    alsa_profile_mount bound
    printf 'external_arc\n' > "$UA_ROOT/.sound"
    alsa_profile_link
    export FAKE_PROFILE_DETACH_PEERS=1
    run_profile_helper recover_profile
    check "same-boot Off recovers the retained session" is "$RC" 0
    check "the checked restart happens after teardown" test -f "$UA_ROOT/.audio-restarted"
    check "all propagated mounts gone" no_mounts
    check "owned ALSA configuration removed" test ! -L "$UA_ROOT/home/root/.asoundrc"
    check "recovery state removed" test ! -e "$profile_record"
    check "runtime session removed" test ! -e "$_session"
    check "stock audioRenderer verified" sp_off_now
    check "Sound Out remains eARC" is "$(sound)" external_arc
}

test_alsa_profile_delayed_handback() {
    alsa_profile_fixture
    alsa_profile_mount bound
    alsa_profile_link
    printf 'usb_speaker\n' > "$UA_ROOT/.sound"
    printf '35\n' > "$UA_ROOT/.tv-volume-tv_speaker_external_arc"
    export FAKE_SOUND_DELAY=7
    run_profile_helper recover_profile
    check "Off waited for the delayed Sound Out acknowledgment" is "$RC" 0
    check "the remembered output is selected" is "$(sound)" tv_speaker_external_arc
    check "the final fallback volume was capped" is "$(cat "$UA_ROOT/.tv-volume")" 10
    check "original mute state restored" test ! -f "$UA_ROOT/.tv-muted"
    check "handoff was requested once" is "$(grep -c 'setSystemSettings.*soundOutput' "$UA_ROOT/.luna.log")" 1
    check "recovery state removed" test ! -e "$profile_record"
}

test_alsa_profile_residual_aliases() {
    alsa_profile_fixture
    cp "$FIX/profile-propagated-paths" "$UA_ROOT/.profile-aliases"
    alsa_profile_mount bound
    "$UA_UMOUNT" -l "$profile_dst"
    "$UA_UMOUNT" -l "$profile_ram"
    run off --accept-audio-restarts
    check "Off clears residual aliases without either primary mount" no_mounts
    check "Off reaches the checked restart" has 'audio services did not become ready'
    check "retains recovery metadata until restart is verified" test -f "$profile_record"
}

test_alsa_profile_alias_conflicts() {
    alsa_profile_fixture
    cp "$FIX/profile-propagated-paths" "$UA_ROOT/.profile-aliases"
    alsa_profile_mount bound
    _mountinfo="$UA_ROOT/proc/self/mountinfo"
    cp "$_mountinfo" "$T/profile.good"
    # shellcheck disable=SC2016 # These expressions are passed to awk.
    for _edit in 'sub("0:58", "0:59")' 'sub("shared:46", "shared:47")' \
        'sub("/var/webos-profile", "/other")' 'sub(" / ", " /override ")' \
        'print; $1=100; $(NF-1)="foreign"' 'print; $2=$1; $1=100; $5=$5 "/child"; $(NF-1)="foreign"'; do
        awk "END {$_edit; print} NR > 1 {print prev} {prev=\$0}" "$T/profile.good" > "$_mountinfo"
        cp "$_mountinfo" "$T/profile.conflict"
        run off --accept-audio-restarts
        check "unverified alias refused ($_edit)" has 'Unexpected systemprofile mounts'
        check "mount table unchanged ($_edit)" cmp -s "$T/profile.conflict" "$_mountinfo"
    done
    check "no profile rescan" not_called debug/rescan
    check "keeps recovery record" test -f "$profile_record"
}

test_alsa_profile_other_owner() {
    alsa_profile_fixture
    alsa_profile_mount bound
    printf 'app.tivibro.tv\n' >> "$(DATA)/owners"
    cp "$UA_ROOT/proc/mounts" "$T/profile.mounts"
    run off --accept-audio-restarts
    check "waits for separate owner" has 'Another USB Audio owner is present'
    check "leaves all mounts in place" cmp -s "$T/profile.mounts" "$UA_ROOT/proc/mounts"
    check "keeps other owner's claim" grep -Fxq app.tivibro.tv "$(DATA)/owners"
    check "keeps recovery record" test -f "$profile_record"
}

test_alsa_profile_ram_only() { test_alsa_profile_partial ram; }
test_alsa_profile_before_rescan() { test_alsa_profile_partial bound; }

for c in fresh check_audiod check_output check_kernel check_configd check_node check_stock \
    on on_twice on_keeps_other_entries flex adopt other_override module module_fails set_fails \
    off off_safe_volume off_quiet_volume_kept off_default_speaker off_sound_fails off_lg_entry off_tivibro owner_bad \
    restart_apply restart_without_hook apply_no_settings apply_configd_late apply_firmware_changed \
    uninstall uninstall_no_storage uninstall_during_update uninstall_ssh_never uninstall_tivibro_stays app_update_refreshes_copy copy_from_tivibro copy_needs_helper \
    use use_off never_switches_by_itself device_status tone backups_kept only_own_files report helper \
    update_newer update_same update_lang update_bad_signature update_wrong_url update_install update_install_fails update_check_edited changes \
    unplug_restores unplug_lg_right unplug_speaker_is_fallback unplug_event_after_reconnect by_hand_kept user_change_remembered event_when_off watch_loop watch_started_and_stopped \
    p26_on p26_off p26_restart_apply p26_restart_without_hook p26_uninstall p26_flex p26_not_taken p26_mount_fails p26_no_profile p26_check \
    copy_old_tv_on copy_old_tv_no_feed copy_chosen_on_lg_tv on_picks_copy_without_16bit formats_su1_dsd on_lg_chosen_without_16bit plug_16bit_stays_lg copy_switch_from_lg copy_switch_to_lg copy_off copy_restart_apply copy_uninstall \
    copy_engine_alsaloop copy_engine_falls_back copy_waits_without_device copy_find_feed copy_find_feed_skips_slow copy_feed_stall_switches copy_feed_fast_switches copy_find_feed_silent copy_volume copy_volume_curve copy_volume_software copy_channels copy_follow_tv copy_follow_old_tv copy_follow_capped copy_uacopy_engine copy_uacopy_settings copy_uacopy_custom_eq copy_uacopy_stall copy_uacopy_cant_open copy_uacopy_soft_volume copy_measure usbonly_quiets_and_restores usbonly_keeps_a_new_volume usbonly_headphone_on_webos26 usbonly_headphone_reverted usbonly_headphone_user_picks_output usbonly_off_and_uninstall usbonly_follow_keeps_level copy_heals copy_heal_stops_at_max copy_settings copy_conf_not_run copy_never_killall; do
    t "$c" "test_$c"
done
t alsa_session_guards_native_and_copy test_alsa_session_guards_native_and_copy
t alsa_app_command_guards test_alsa_app_command_guards
t alsa_output_choice test_alsa_output_choice
t alsa_packaged_recovery test_alsa_packaged_recovery
t alsa_packaged_pinned_off test_alsa_packaged_pinned_off
t alsa_legacy_boot_recovery test_alsa_legacy_boot_recovery
t alsa_native_passthrough test_alsa_native_passthrough
t alsa_ambiguous_playback test_alsa_ambiguous_playback
t usb_playback_with_capture_only test_usb_playback_with_capture_only
t alsa_armed_report test_alsa_armed_report
for c in alsa_profile_activation_conflict alsa_profile_ram_only alsa_profile_before_rescan \
    alsa_profile_rescan_failure alsa_profile_flag_still_enabled alsa_profile_foreign_mount alsa_profile_other_owner \
    alsa_profile_propagated_activation alsa_profile_recover_propagated alsa_profile_delayed_handback alsa_profile_residual_aliases \
    alsa_profile_alias_conflicts; do
    t "$c" "test_$c"
done

echo
echo "$pass passed, $fail failed ($SHELL_NAME)"
[ $fail = 0 ] || { echo "failed:$failed"; exit 1; }

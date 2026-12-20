#!/bin/sh
# Exercise the controller with real files and fake LG, systemd and USB state.
set -eu
HERE=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
TEST_ROOT=$(mktemp -d)
trap 'rm -rf "$TEST_ROOT"' EXIT
umask 077
passed=0

die() { printf '%s\n' "$*" >&2; exit 1; }
say() { printf '%s\n' "$*"; }
record() { printf '%s\n' "$*" >> "$R/trace"; }
alsa_recovery_pending() { [ -e "$ALSA_RECORD" ] || [ -L "$ALSA_RECORD" ]; }

load_controller() {
    # shellcheck source=alsa/session.sh
    . "$HERE/alsa/session.sh"
}

# Exercise the production hook and route helpers without starting the app CLI.
sed -n '/^hook_write() {/,/^hook_remove() {/p; /^alsa_recovery_copy() (/,/^)/p; /^alsa_save_sound_out() (/,/^)/p; /^alsa_status() (/,/^)/p; /^app_gone() {/,/^}/p' \
    "$HERE/usb-audio.sh" > "$TEST_ROOT/hook-helpers"
# shellcheck source=/dev/null
. "$TEST_ROOT/hook-helpers"

setup() {
    R="$TEST_ROOT/$1"
    ALSA_RUNTIME="$R/tmp/ua-alsa"
    ALSA_SESSION="$ALSA_RUNTIME/session"
    ALSA_LEGACY_SESSION="$R/run/ua-alsa-session"
    DATA="$R/data"
    ALSA_RECORD="$DATA/alsa-compat"
    SP_SRC='usb-audio-profile'
    OWNERS="$R/owners"
    ADDED="$DATA/added"
    PREV="$DATA/prev-output"
    HOOK="$R/50-usb-audio"
    MODE=profile
    MOUNTS="$R/mounts"
    ASOUND="$R/asound"
    mkdir -p "$R/run" "$R/tmp" "$R/home/root" "$R/proc/sys/kernel/random" "$R/usr/share/alsa" "$R/usr/bin" "$ASOUND"
    chmod 555 "$R/run"
    chmod 1777 "$R/tmp"
    printf '#!/bin/sh\nexit 1\n' > "$R/usr/bin/aplay"
    chmod +x "$R/usr/bin/aplay"
    PATH="$R/usr/bin:$PATH"
    stock="$R/usr/share/alsa/alsa.conf"
    printf '%s\n' '# stock placeholder' > "$stock"
    printf '%s\n' 'aabb1122-aabb-1122-aabb-aabb1122aabb' > "$R/proc/sys/kernel/random/uuid"
    printf '%s\n' '00000000-0000-0000-0000-000000000001' > "$R/proc/sys/kernel/random/boot_id"
    printf '%s\n' '10.00 10.00' > "$R/proc/uptime"
    printf 'tmpfs %s/tmp tmpfs rw,relatime 0 0\n' "$R" > "$MOUNTS"
    printf 'external_arc\n' > "$R/route"
    printf '1\n' > "$R/invocation"
    printf '1\n' > "$R/pair-invocation"
    printf '1\n' > "$R/endpoint"
    printf '2\n' > "$R/index"
    mkdir "$ASOUND/card2"
    printf 'A7P\n' > "$ASOUND/card2/id"
    printf '%s\n' "$R/sys/devices/trial/interface" > "$R/interface"
    : > "$R/trace"
    load_controller
    mkdir -p "$R/etc/alsa/conf.d" "$R/usr/share/alsa/alsa.conf.d"
    includes="$R/etc/alsa/conf.d"
    targets="$R/usr/share/alsa/alsa.conf.d"
    printf '# fixture for system PCM names\n' > "$R/etc/asound.conf"
    printf '# fixture for PulseAudio PCM names\n' > "$targets/50-pulseaudio.conf"
    printf '# fixture for the default PCM\n' > "$targets/99-pulseaudio-default.conf"
    ln -s ../../../usr/share/alsa/alsa.conf.d/50-pulseaudio.conf "$includes/50-pulseaudio.conf"
    ln -s ../../../usr/share/alsa/alsa.conf.d/99-pulseaudio-default.conf "$includes/99-pulseaudio-default.conf"
    # Use made-up config contents while keeping the production profile matcher.
    reviewed=$(sha256sum "$stock" "$R/etc/asound.conf" "$targets/50-pulseaudio.conf" \
        "$targets/99-pulseaudio-default.conf" | awk '{printf "%s ", $1}')
    alsa_reviewed_c3() { printf '%s\n' "$reviewed"; }
    fixture_uid=$(id -u)
    # The fake TV runs without root. Preserve real modes and inode checks.
    stat() {
        if [ "$1" = -c ] && [ "$2" = '%u %a' ]; then
            case "$3" in
                "$R/run"|"${foreign_path:-/not-a-fixture}") printf '6089 %s\n' "$(command stat -c %a "$3")"; return ;;
                "$R"/*)
                    metadata=$(command stat "$@") || return 1
                    case "$metadata" in
                        "$fixture_uid "*) printf '0 %s\n' "${metadata#* }"; return ;;
                    esac
                    ;;
            esac
        fi
        command stat "$@"
    }
    is_root() { return 0; }
    LUNA=false
    alsa_dir_ok() { [ -d "$1" ] && [ ! -L "$1" ]; }
    alsa_scope() { [ ! -f "$R/bad-scope" ] && [ ! -f "$R/service-starting" ]; }
    alsa_quiet() { return 0; }
    # shellcheck disable=SC2329 # The controller calls this through its readiness predicate.
    alsa_running() {
        [ ! -f "$R/service-starting" ] || return 1
        i=$(cat "$R/invocation")
        pid=$i
        if [ "$pid" = 1 ]; then pid=101; fi
        printf '%s %032d %s %032d\n' "$pid" "$i" "$(alsa_boot_generation || say none)" "$(cat "$R/pair-invocation")"
    }
    alsa_activation_runtime() {
        [ ! -f "$R/ineligible-runtime" ] && alsa_config_clear '' "${2:-}"
    }
    alsa_ctl() {
        case "$1" in
            restart)
                [ "${3:-}" = --no-block ] || return 1
                if grep -Eq ' restoring( |$)' "$ALSA_RECORD" 2>/dev/null; then
                    record restore-restart
                    [ ! -e "$alsa_link" ] && [ ! -L "$alsa_link" ] || return 1
                    [ ! -f "$R/fail-restore" ] || return 1
                    if [ "$case_name" = app-delayed-off-route ]; then
                        printf '%s usb_speaker\n' "$(( $(alsa_uptime) + 5 ))" > "$R/route-change"
                    fi
                else
                    record activation-restart
                    [ "$(cat "$ALSA_SESSION/gate.conf")" = '!ua_alsa_gate {}' ] &&
                        [ -L "$alsa_link" ] &&
                        [ ! -f "$R/fail-activation" ] || return 1
                    grep -Eq ' activating( |$)' "$ALSA_RECORD" || return 1
                    case "$case_name" in
                        app-hook-replaced) printf 'S=%s\nexit 99\n' "$ALSA_SCRIPT" > "$HOOK" ;;
                        app-native-changed) : > "$R/native-live" ;;
                        app-runtime-after-restart) : > "$R/ineligible-runtime" ;;
                        app-restart-fallback) printf 'tv_speaker\n' > "$R/route" ;;
                        startup-fallback|startup-later-choice)
                            if [ -f "$R/rebooted" ]; then
                                check test "$(alsa_status)" = working
                                printf 'tv_speaker\n' > "$R/route"
                            fi
                            ;;
                        app-generation-changed) printf 'g33333333333333333333333333333333\n' > "$ALSA_RUNTIME/generation" ;;
                    esac
                fi
                old=$(cat "$R/invocation")
                printf '%s\n' "$((old + 1))" > "$R/invocation"
                old=$(cat "$R/pair-invocation")
                if [ "$case_name" = app-restart-deadline ]; then return 0; fi
                if [ "$case_name" = startup-readiness ] && [ -f "$R/rebooted" ]; then
                    printf '%s %s\n' "$(( $(alsa_uptime) + 6 ))" "$((old + 1))" > "$R/pair-ready"
                else
                    printf '%s\n' "$((old + 1))" > "$R/pair-invocation"
                fi
                ;;
            show)
                [ ! -f "$R/unreadable-service" ] || return 1
                case "$3:$4:$5:${6:-}" in
                    -p:MainPID:-p:InvocationID)
                        pid=$(cat "$R/invocation")
                        if [ "$pid" = 1 ]; then pid=101; fi
                        printf 'MainPID=%s\nActiveState=active\nInvocationID=' "$pid"
                        ;;
                    -p:InvocationID:--value:) ;;
                    *) return 1 ;;
                esac
                case "$2" in
                    audiooutputd.service) printf '%032d\n' "$(cat "$R/invocation")" ;;
                    audiod.service) printf '%032d\n' "$(cat "$R/pair-invocation")" ;;
                    *) return 1 ;;
                esac
                ;;
            is-active) return 0 ;;
            *) return 1 ;;
        esac
    }
    alsa_find_index() {
        found=$(cat "$R/index")
        case "$found" in [0-9]|[1-9][0-9]) printf '%s\n' "$found" ;; *) return 1 ;; esac
    }
    alsa_endpoint() {
        [ "$(alsa_find_index)" = "$alsa_index" ] || return 1
        if [ -f "$R/native-tuple" ]; then printf 'native\n'; else printf 'convert\n'; fi
        cat "$R/endpoint" "$R/interface"
    }
    sound_get() { cat "$R/route"; }
    is_usb() { [ "$1" = usb_speaker ]; }
    sound_set() { record "select $1"; printf '%s\n' "$1" > "$R/route"; }
    sound_handback() { record "handback $1"; printf '%s\n' "$1" > "$R/route"; }
    sp_live() {
        LIVE=''
        if [ -f "$R/native-live" ] || [ -f "$R/mounted" ]; then LIVE=usbSoundOutput; fi
    }
    watch_pid() { return 1; }
    sp_on() {
        record profile-on
        case "$case_name" in app-interrupted-native) exit 130 ;; esac
        grep -Eq ' native( |$)' "$ALSA_RECORD" && [ -f "$ADDED" ] && [ "$(owners)" = "$APP_ID" ] || return 1
        grep -Fq "i$(printf '%032d' "$(cat "$R/invocation")") {" "$ALSA_SESSION/gate.conf" || return 1
        : > "$R/mounted"
    }
    owners() { if [ -f "$OWNERS" ]; then cat "$OWNERS"; fi; }
    copying() { return 1; }
    copy_pid() { return 1; }
    sleep() {
        tick=$(( $(alsa_uptime) + $1 ))
        printf '%s.00 0.00\n' "$tick" > "$R/proc/uptime"
        if [ -f "$R/service-starting" ] && [ "$tick" -ge "$(cat "$R/service-starting")" ]; then
            rm "$R/service-starting"
            record wait-ready
        fi
        for event in pair-ready route-change usb-ready; do
            [ -f "$R/$event" ] || continue
            read -r when value < "$R/$event"
            [ "$tick" -ge "$when" ] || continue
            case "$event" in
                pair-ready) printf '%s\n' "$value" > "$R/pair-invocation"; record pair-ready ;;
                route-change) printf '%s\n' "$value" > "$R/route"; record route-change ;;
                usb-ready) printf '%s\n' "$value" > "$R/index"; record usb-ready ;;
            esac
            rm "$R/$event"
        done
    }
    timeout() {
        shift
        [ "$1:$2:$3:$4" = "udevadm:trigger:--action=add:$R/sys/devices/trial/interface" ] || return 1
        record rediscover
        grep -Fq "i$(printf '%032d' "$(cat "$R/invocation")") {" "$ALSA_SESSION/gate.conf" || return 1
        case "$case_name:$(test ! -f "$R/rebooted" || say rebooted)" in
            app-restart-fallback:|startup-fallback:rebooted) ;;
            app-delayed-route:) printf '%s usb_speaker\n' "$(( $(alsa_uptime) + 5 ))" > "$R/route-change" ;;
            startup-later-choice:rebooted) printf 'external_optical\n' > "$R/route" ;;
            *) printf 'usb_speaker\n' > "$R/route" ;;
        esac
        case "$case_name" in
            endpoint-changes) printf '2\n' > "$R/endpoint" ;;
            unexpected-restart) printf '3\n' > "$R/invocation" ;;
            udev-fails) return 1 ;;
        esac
    }
    # Intercept the playback test while running the real configuration CLI.
    sh() {
        if [ "$2" = probe ]; then
            [ "$3:$4" = A7P:2 ] || return 1
            record probe
            [ ! -f "$R/fail-probe" ]
        else command sh "$@"; fi
    }
}

check() {
    if ! "$@"; then die "$case_name failed.  See $R/output and $R/trace for this run."; fi
}
missing() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
expect_trace() { [ "$(cat "$R/trace")" = "$1" ]; }

(
    case_name=runtime_storage
    setup "$case_name"
    mkdir -m 700 "$R/tmp/usb-audio"
    check alsa_runtime_ok
    check missing "$ALSA_RUNTIME"
    chmod 777 "$R/tmp"
    if alsa_runtime_ok; then die "A non-sticky /tmp was accepted."; fi
    chmod 1777 "$R/tmp"
    printf 'tmpfs %s/tmp tmpfs ro 0 0\n' "$R" > "$MOUNTS"
    if alsa_runtime_ok; then die "A read-only /tmp was accepted."; fi
    printf 'tmpfs %s/tmp tmpfs rw 0 0\n' "$R" > "$MOUNTS"
    ln -s "$R/tmp/usb-audio" "$ALSA_RUNTIME"
    if alsa_runtime_ok; then die "A symlinked private parent was accepted."; fi
    rm "$ALSA_RUNTIME"
    mkdir -m 700 "$ALSA_RUNTIME"
    : > "$ALSA_RUNTIME/lock"
    if foreign_path=$ALSA_RUNTIME alsa_runtime_ok; then die "A foreign-owned private parent was accepted."; fi
    if (alsa_lock); then die "An older unmanaged lock was allowed to seed a new generation."; fi
    rm "$ALSA_RUNTIME/lock"
    ln -s "$R/unrelated" "$ALSA_RUNTIME/lock"
    if alsa_runtime_ok; then die "A dangling lock was accepted."; fi
    rm "$ALSA_RUNTIME/lock"
    mkdir "$ALSA_RUNTIME/lock"
    if alsa_runtime_ok; then die "A directory in place of the lock was accepted."; fi
    rmdir "$ALSA_RUNTIME/lock" "$ALSA_RUNTIME"

    alsa_lock
    first_generation=$(alsa_boot_generation)
    if (exec 9>&-; alsa_lock) > "$R/concurrent" 2>&1; then
        die "A second controller obtained the live session lock."
    fi
    check grep -q 'holds the lock' "$R/concurrent"
    exec 9>&-
    alsa_lock
    check test "$(alsa_boot_generation)" = "$first_generation"
    check test -d "$R/tmp/usb-audio"
)
passed=$((passed + 1))
printf 'ok   runtime_storage\n'
(
    case_name=c3_config
    setup "$case_name"
    check alsa_config_clear
    mkdir -p "$R/home/root/.config/alsa"
    if alsa_config_clear; then die "XDG ALSA config accepted."; fi
    rmdir "$R/home/root/.config/alsa"
    ln -s nowhere "$includes/.unknown"
    if alsa_config_clear; then die "Unknown dangling include accepted."; fi
    rm "$includes/.unknown"
    ln -s ../../../usr/share/alsa/alsa.conf.d/50-pulseaudio.conf "$includes/51-unknown.conf"
    if alsa_config_clear; then die "Unreviewed include name accepted."; fi
    rm "$includes/51-unknown.conf"
    mkdir -p "$R/usr/etc/alsa/conf.d"
    ln -s "$targets/50-pulseaudio.conf" "$R/usr/etc/alsa/conf.d/50-pulseaudio.conf"
    if alsa_config_clear; then die "Duplicate reviewed include accepted."; fi
    rm "$R/usr/etc/alsa/conf.d/50-pulseaudio.conf"
    rm "$includes/50-pulseaudio.conf"
    if alsa_config_clear; then die "Incomplete reviewed include set accepted."; fi
    cp "$targets/50-pulseaudio.conf" "$R/alternate.conf"
    ln -s "$R/alternate.conf" "$includes/50-pulseaudio.conf"
    if alsa_config_clear; then die "Unexpected include target accepted."; fi
    rm "$includes/50-pulseaudio.conf"
    ln -s "$targets/50-pulseaudio.conf" "$includes/50-pulseaudio.conf"
    check alsa_config_clear
    printf '# modified fixture\n' >> "$targets/50-pulseaudio.conf"
    if alsa_config_clear; then die "Modified PulseAudio include accepted."; fi
    cp "$R/alternate.conf" "$targets/50-pulseaudio.conf"
    printf '# modified fixture\n' >> "$R/etc/asound.conf"
    if alsa_config_clear; then die "Modified system config accepted."; fi
)
passed=$((passed + 1))
printf 'ok   c3_config\n'
(
    case_name=stock_runtime
    setup "$case_name"
    # Restore the real inspection functions, with the synthetic profile hashes.
    load_controller
    alsa_reviewed_c3() { printf '%s\n' "$reviewed"; }
    AUDIOD="$R/usr/sbin/audiod"
    mkdir -p "$R/usr/sbin" "$R/usr/bin" "$R/lib" "$R/usr/lib" "$R/proc/101" "$R/proc/102"
    lib="$R/usr/lib/libasound.so.2.0.0"
    : > "$lib"
    : > "$R/usr/lib/libsystrim.so.3.0.0"
    : > "$alsa_exe"
    : > "$AUDIOD"
    : > "$R/usr/bin/aplay"
    chmod +x "$R/usr/bin/aplay"
    ln -s libsystrim.so.3.0.0 "$R$alsa_preload"
    ln -s libasound.so.2.0.0 "$R/usr/lib/libasound.so.2"
    ln "$lib" "$R/lib/libasound.so.2.0.0"
    ln -s libasound.so.2.0.0 "$R/lib/libasound.so.2"
    ln -s "$alsa_exe" "$R/proc/101/exe"
    ln -s "$AUDIOD" "$R/proc/102/exe"
    ln -s / "$R/proc/101/root"
    printf 'Uid:\t0\t0\t0\t0\n' > "$R/proc/101/status"
    printf 'INVOCATION_ID=%032d\000HOME=/home/root\000LD_PRELOAD=%s\000LD_LIBRARY_PATH=%s\000' \
        1 /usr/lib/libsystrim.so.3 /mnt/bsppart/bsp/lib:/mnt/bsppart/bsp/usr/lib:/mnt/license/usr/lib > "$R/proc/101/environ"
    printf 'boot\n' > "$R/proc/sys/kernel/random/boot_id"
    mkdir -p "$R/mnt/bsppart/bsp/lib" "$R/mnt/bsppart/bsp/usr/lib" "$R/mnt/license/usr/lib"
    alsa_lock
    map_line() {
        python3 -c 'import os, sys
s = os.stat(sys.argv[1])
print("%s r-xp 00000000 %02x:%02x %d %s" %
      (sys.argv[3], os.major(s.st_dev), os.minor(s.st_dev), s.st_ino, sys.argv[2]))' "$R$1" "$1" "$2"
    }
    {
        map_line /usr/lib/libasound.so.2.0.0 100-200
        map_line /usr/lib/libsystrim.so.3.0.0 200-300
        map_line /usr/lib/libasound.so.2.0.0 400-500
    } > "$R/proc/101/maps"
    alsa_ctl() {
        unit=$2
        case "$3:$4:${5:-}" in
            --all:-p:DropInPaths)
                printf 'DropInPaths=%s\nNeedDaemonReload=no\nBoundBy=\nConsistsOf=\nPropagatesStopTo=\n' "${drop_in:-}"
                printf 'ExecStartPre=%s\n' "${start_pre:-}"
                printf 'Type=%s\nRestart=%s\n' "${service_type:-simple}" "${restart_policy:-on-failure}"
                if [ "$unit" = audiod.service ]; then
                    printf 'RequiredBy=\nRequires=%s\n' "${requires:-audiooutputd.service}"
                    printf 'ExecStart={ path=%s ; argv[]=/usr/sbin/audiod %s }%s\n' \
                        "${audiod_command:-/usr/sbin/audiod}" "${audiod_args:--d}" "${extra_command:-}"
                else
                    printf 'RequiredBy=%s\nEnvironment=%s\n' "${required_by:-audiod.service}" "${unit_environment-LD_PRELOAD=$alsa_preload}"
                    printf 'ExecStart={ path=/usr/sbin/audiooutputd ; argv[]=/usr/sbin/audiooutputd ; ignore_errors=no ; pid=101 ; status=0/0 }\n'
                fi
                ;;
            -p:MainPID:--value) printf '101\n' ;;
            -p:InvocationID:--value) printf '%032d\n' 1 ;;
            -p:MainPID:-p)
                if [ "$unit" = audiod.service ]; then printf 'MainPID=102\nInvocationID=%032d\n' 2
                else printf 'MainPID=101\nInvocationID=%032d\n' 1; fi
                printf 'ActiveState=active\n'
                ;;
            -p:ActiveState:-p)
                printf 'ActiveState=active\nActiveEnterTimestampMonotonic=1000000\n'
                printf 'StartLimitIntervalUSec=%s\nStartLimitBurst=%s\n' "${interval:-10s}" "${burst:-5}"
                ;;
            *) return 1 ;;
        esac
    }
    find_node() { printf 'clock\n'; }
    # shellcheck disable=SC2329 # alsa_quiet calls the program named by find_node.
    clock() { printf '13000000\n'; }
    check alsa_scope
    check alsa_quiet
    alsa_old=$(alsa_running)
    check test "$alsa_old" = "$(printf '101 %032d %s %032d' 1 "$(alsa_boot_generation)" 2)"
    cp "$R/proc/101/maps" "$R/original"
    awk 'NR == 1 {$4="ff:ff"} {print}' "$R/original" > "$R/proc/101/maps"
    if alsa_activation_runtime "$alsa_old"; then die "Different mapped library device accepted."; fi
    awk 'NR == 1 {$5="1"} {print}' "$R/original" > "$R/proc/101/maps"
    if alsa_activation_runtime "$alsa_old"; then die "Different mapped library inode accepted."; fi
    refs="$R/proc/101/map_files"
    mkdir "$refs"
    ln -s "$lib" "$refs/100-200"
    ln -s "$R/usr/lib/libsystrim.so.3.0.0" "$refs/200-300"
    ln -s "$lib" "$refs/400-500"
    awk '{$4="00:2d"; print}' "$R/original" > "$R/proc/101/maps"
    check alsa_activation_runtime "$alsa_old"
    awk 'NR == 3 {$0=$0 " (deleted)"} {print}' "$R/original" > "$R/proc/101/maps"
    if alsa_activation_runtime "$alsa_old"; then die "Deleted segment accepted."; fi
    cp "$R/original" "$R/proc/101/maps"
    rm "$refs/400-500"
    if alsa_activation_runtime "$alsa_old"; then die "Missing mapped reference fell back to maps."; fi
    ln -s "$AUDIOD" "$refs/400-500"
    if alsa_activation_runtime "$alsa_old"; then die "Substituted mapped segment fell back to maps."; fi
    rm "$refs/400-500"
    ln -s "$lib" "$refs/400-500"
    if drop_in=override.conf alsa_scope; then die "Unit drop-in accepted."; fi
    if start_pre=unexpected alsa_scope; then die "Unexpected unit startup command accepted."; fi
    service_type=notify restart_policy=no unit_environment='LD_LIBRARY_PATH=/vendor/dependencies LG_AUDIO=1' alsa_scope ||
        die "Compatible service properties were rejected."
    if unit_environment=LD_PRELOAD=/tmp/replacement.so alsa_scope; then die "Unexpected preload accepted."; fi
    if unit_environment='"LD_PRELOAD=/usr/lib/libsystrim.so.3 /tmp/replacement.so"' alsa_scope; then
        die "Multiple preloads inside a quoted assignment were accepted."
    fi
    audiod_args='--different-stock-args' alsa_scope || die "Changed systemd command rendering was rejected."
    if audiod_command=/bin/sh alsa_scope; then die "Wrapped audiod executable accepted."; fi
    if extra_command=' { path=/bin/sh ; }' alsa_scope; then die "Multiple service commands accepted."; fi
    if requires=unrelated.service alsa_scope; then die "Missing audiod dependency accepted."; fi
    if required_by='audiod.service unrelated.service' alsa_scope; then die "Unexpected restart dependency accepted."; fi
    interval=250ms burst=2 alsa_quiet || die "An ordinary short restart limit was rejected."
    if interval=1min alsa_quiet; then die "An unbounded readiness delay was accepted."; fi
    cp "$R/proc/101/environ" "$R/env"
    printf 'HOME=/home/root\000INVOCATION_ID=%032d\000' 1 > "$R/proc/101/environ"
    check alsa_activation_runtime "$alsa_old"
    cp "$R/env" "$R/proc/101/environ"
    printf 'HOME=/home/root\000INVOCATION_ID=%032d\000LD_LIBRARY_PATH=/usr/lib:/mnt/bsppart/bsp/usr/lib\000' \
        1 > "$R/proc/101/environ"
    check alsa_activation_runtime "$alsa_old"
    printf 'HOME=/home/root\000INVOCATION_ID=%032d\000LD_LIBRARY_PATH=/vendor/dependencies:/tmp/optional\000ALSA_PCM_CARD=LG\000LD_BIND_NOW=1\000' \
        1 > "$R/proc/101/environ"
    check alsa_activation_runtime "$alsa_old"
    tr '\000' '\n' < "$R/env" | sed 's|^LD_PRELOAD=.*|LD_PRELOAD=/tmp/replacement.so|' |
        tr '\n' '\000' > "$R/proc/101/environ"
    if alsa_activation_runtime "$alsa_old"; then die "Unexpected audiooutputd preload accepted."; fi
    cp "$R/env" "$R/proc/101/environ"
    printf 'LD_AUDIT=/tmp/audit.so\000' >> "$R/proc/101/environ"
    if alsa_activation_runtime "$alsa_old"; then die "Unexpected audiooutputd audit library accepted."; fi
    cp "$R/env" "$R/proc/101/environ"
    printf 'ALSA_CONFIG_PATH=/unknown\000' >> "$R/proc/101/environ"
    if alsa_activation_runtime "$alsa_old"; then die "Unknown process ALSA config accepted."; fi
    cp "$R/env" "$R/proc/101/environ"
    view="$R/process-root"
    mkdir -p "$view$R/tmp"
    ln -s "$R/home" "$view$R/home"
    ln -s "$R/usr" "$view$R/usr"
    rm "$R/proc/101/root"
    ln -s "$view" "$R/proc/101/root"
    if alsa_activation_runtime "$alsa_old"; then die "A different /tmp in the audio service namespace was accepted."; fi
    rmdir "$view$R/tmp"
    ln -s "$R/tmp" "$view$R/tmp"
    ln -s "$R/mnt" "$view$R/mnt"
    ln -s "$R/etc" "$view$R/etc"
    check alsa_activation_runtime "$alsa_old"
    rm "$view$R/etc"
    mkdir "$view$R/etc"
    cp -R "$R/etc/." "$view$R/etc/"
    check alsa_activation_runtime "$alsa_old"
    printf 'different configuration\n' > "$view$R/etc/asound.conf"
    if alsa_activation_runtime "$alsa_old"; then die "A private system configuration was accepted."; fi
)
passed=$((passed + 1))
printf 'ok   stock_runtime\n'

setup_app() {
    setup "$1"
    ALSA_STORE="$R/alsa-recovery"
    ALSA_SCRIPT="/alsa-recovery/usb-audio.sh"
    ALSA_OLD_RECORD=$ALSA_RECORD
    ALSA_RECORD="$ALSA_STORE/record"
    APP_ID=org.ohmybahgosh.usbaudio
    APPS="$R/apps"
    HBC_APP="$APPS/org.webosbrew.hbchannel"
    # shellcheck disable=SC2034 # The extracted app_gone helper reads this.
    GONE_WAIT=0
    mkdir -p "$APPS/$APP_ID" "$HBC_APP" "$R/sys/devices/trial"
    : > "$HBC_APP/appinfo.json"
    # shellcheck disable=SC2329 # The extracted app_gone helper calls this.
    now() { say 1000; }
    : > "$APPS/$APP_ID/appinfo.json"
    : > "$ASOUND/cards"
    printf '1234\n' > "$R/sys/devices/trial/idVendor"
    printf '5678\n' > "$R/sys/devices/trial/idProduct"
    usb_playback_entries() { cat "$R/index"; }
    SELF="$HERE/usb-audio.sh"
    HELPER="$HERE/ua.js"
    mkdir -p "$APPS/$APP_ID/assets/alsa"
    cp "$SELF" "$HELPER" "$APPS/$APP_ID/assets/"
    cp "$HERE/alsa/session.sh" "$HERE/alsa/compat.sh" "$APPS/$APP_ID/assets/alsa/"
    default_owner() { say "$APP_ID"; }
    # shellcheck disable=SC2329 # The extracted route helper calls this mock.
    alsa_load() { return 0; }
    alsa_update_busy() { [ -f "$R/updating" ]; }
    secure_data() { mkdir -p "$DATA"; }
    note_prev() { write_file "$PREV" "$(sound_get)"; }
    write_file() { printf '%s\n' "$2" > "$1.new" && mv "$1.new" "$1"; }
    owner_add() { printf '%s\n' "$1" > "$OWNERS"; }
    owner_del() {
        check test -f "$ALSA_RECORD"
        check missing "$ALSA_SESSION"
        check missing "$alsa_link"
        owners | awk -v owner="$1" '$0 != owner' > "$OWNERS.new" && mv "$OWNERS.new" "$OWNERS"
    }
    watch_start() { [ ! -e /proc/self/fd/9 ] && [ "$1" = "$R$ALSA_SCRIPT" ] && record watch-start; }
    watch_stop() { record watch-stop; }
    sync() { :; }
    sp_mount_layout() { if [ -f "$R/mounted" ]; then say bound; else say clear; fi; }
    lg_handback() {
        [ "$1" = require-output ] || return 1
        route=${3:-}
        [ -n "$route" ] || return 1
        if is_usb "$route"; then
            previous=$(cat "$PREV" 2>/dev/null || :)
            sound_handback "${previous:-$2}" || return 1
        fi
    }
    sp_off() {
        [ "$(cat "$ALSA_SESSION/gate.conf" 2>/dev/null || :)" != "$(command sh "$alsa_compat" authorize 00000000000000000000000000000002 A7P)" ] ||
            return 1
        [ "$1" = "$SP_SRC-aabb1122aabb1122aabbaabb1122aabb" ] || return 1
        rm -f "$R/mounted"
        record profile-off
    }
}

app_case() (
    case_name=$1
    setup_app "$case_name"
    check test "$(alsa_app_status)" = disabled
    if [ "$case_name" = app-mixed ] || [ "$case_name" = app-updating ]; then
        if [ "$case_name" = app-mixed ]; then
            mkdir -p "$APPS/app.tivibro.tv/assets"
            printf 'VERSION="1.3.0"\n' > "$APPS/app.tivibro.tv/assets/usb-audio.sh"
        else
            : > "$R/updating"
        fi
        if cmd_alsa_app on; then die "Accepted incompatible installed code or an ongoing update."; fi
        check missing "$ALSA_STORE"
        check missing "$alsa_link"
        if grep -q restart "$R/trace"; then die "Restarted before rejecting activation."; fi
        return 0
    fi
    if [ "$case_name" = app-conflict ]; then
        ln -s "$R/unrelated" "$alsa_link"
        if cmd_alsa_app on; then die "Accepted an unknown dangling link."; fi
        check test "$(readlink "$alsa_link")" = "$R/unrelated"
        check missing "$ALSA_RECORD"
        return 0
    fi
    if [ "$case_name" = app-foreign-hook ]; then
        # Even the exact owned template is foreign if present at preflight.
        check hook_write "$ALSA_SCRIPT" "${ALSA_SCRIPT%/*}/boot.log"
        if cmd_alsa_app on; then die "Accepted a preexisting startup hook."; fi
        check test -f "$HOOK"
        check missing "$ALSA_RECORD"
        check test ! -s "$R/trace"
        return 0
    fi
    case "$case_name" in
        app-hook-replaced|app-native-changed)
            if cmd_alsa_app on; then die "Accepted a precondition change during restart."; fi
            check grep -Fxq '!ua_alsa_gate {}' "$ALSA_SESSION/gate.conf"
            check grep -Eq ' loaded( |$)' "$ALSA_RECORD"
            check expect_trace 'probe
activation-restart'
            if [ "$case_name" = app-hook-replaced ]; then
                check cmd_alsa_app off
                check grep -Fxq 'exit 99' "$HOOK"
                check missing "$ALSA_RECORD"
            fi
            return 0
            ;;
    esac
    if [ "$case_name" = app-runtime-after-restart ]; then
        if cmd_alsa_app on; then die "Armed conversion with an ineligible runtime."; fi
        check grep -Eq ' loaded ' "$ALSA_RECORD"
        check grep -Fxq '!ua_alsa_gate {}' "$ALSA_SESSION/gate.conf"
        check missing "$ADDED"
        check cmd_alsa_app off
        check expect_trace 'probe
activation-restart
restore-restart'
        check missing "$ALSA_RECORD"
        check missing "$alsa_link"
        return 0
    fi
    case "$case_name" in
        app-probe-fails) : > "$R/fail-probe" ;;
        app-missing-player) rm "$R/usr/bin/aplay" ;;
    esac
    if [ "$case_name" = app-usb-start ]; then
        printf 'usb_speaker\n' > "$R/route"
        if cmd_alsa_app on; then die "Accepted USB as the starting Sound Out."; fi
        check test ! -s "$R/trace"
        check missing "$ALSA_RECORD"
        return 0
    fi
    if [ "$case_name" = app-activation-uncertain ] || [ "$case_name" = app-restart-deadline ]; then
        if [ "$case_name" = app-activation-uncertain ]; then : > "$R/fail-activation"; fi
        if cmd_alsa_app on; then die "Accepted a failed activation restart."; fi
        check test "$(alsa_app_status)" = 'recovery-needed Activation or restoration is incomplete.'
        if cmd_alsa_app off; then die "Accepted an uncertain activation after recovery."; fi
        check test "$(grep -c restart "$R/trace")" = 1
        check missing "$alsa_link"
        check test -f "$ALSA_RECORD"
        rm -r "$ALSA_RUNTIME"
        printf '%s\n' 'cdde1122-cdde-1122-cdde-cdde1122cdde' > "$R/proc/sys/kernel/random/uuid"
        check cmd_alsa_app reconcile
        check missing "$ALSA_RECORD"
        check test "$(grep -c restart "$R/trace")" = 1
        return 0
    fi
    if [ "$case_name" = app-generation-changed ]; then
        if cmd_alsa_app on; then die "A restart across different generations was accepted."; fi
        check grep -q ' activating ' "$ALSA_RECORD"
        if cmd_alsa_app off; then die "Accepted live state with a different runtime generation."; fi
        check expect_trace 'probe
activation-restart'
        return 0
    fi
    if [ "$case_name" = app-generation-missing ]; then
        check cmd_alsa_app on
        rm "$ALSA_RUNTIME/generation"
        if cmd_alsa_app reconcile || cmd_alsa_app off; then die "Treated a missing token as a reboot."; fi
        check missing "$ALSA_RUNTIME/generation"
        check test -L "$alsa_link"
        check test "$(grep -c restart "$R/trace")" = 1
        return 0
    fi
    if [ "$case_name" = app-prepared ]; then
        secure_data
        app_nonce=$(alsa_nonce)
        (alsa_lock)
        app_boot=$(alsa_boot_generation)
        app_owner=$APP_ID app_output=external_arc
        check alsa_stage_recovery
        check cmd_alsa_app off
        check missing "$ALSA_RECORD"
        check test ! -s "$R/trace"
        return 0
    fi
    if [ "$case_name" = app-prepared-link ]; then
        secure_data
        app_nonce=$(alsa_nonce)
        (alsa_lock)
        app_boot=$(alsa_boot_generation)
        app_owner=$APP_ID app_output=external_arc
        check alsa_stage_recovery
        check mkdir -m 700 -p "$ALSA_SESSION"
        ln -s "$ALSA_SESSION/override.$app_nonce.conf" "$alsa_link"
        : > "$R/bad-scope"
        if cmd_alsa_app off; then die "Accepted an unverified restoration scope."; fi
        check missing "$alsa_link"
        check grep -Eq ' loaded( |$)' "$ALSA_RECORD"
        rm "$R/bad-scope"
        check cmd_alsa_app off
        check test "$(grep -c restore-restart "$R/trace")" = 1
        return 0
    fi
    if [ "$case_name" = app-interrupted-native ]; then
        if cmd_alsa_app on; then die "Accepted interrupted native enable."; fi
        check test "$(alsa_app_status)" = 'recovery-needed Activation or restoration is incomplete.'
        check grep -Fxq '!ua_alsa_gate {}' "$ALSA_SESSION/gate.conf"
        check cmd_alsa_app off
        check missing "$ALSA_RECORD"
        check test "$(grep -c restart "$R/trace")" = 2
        return 0
    fi
    app_expected_route=external_arc
    if [ "$case_name" = app-speaker-start ]; then app_expected_route=tv_speaker; fi
    printf '%s\n' "$app_expected_route" > "$R/route"
    check cmd_alsa_app on
    check test "$(alsa_app_status)" = armed
    check test "$(owners)" = "$APP_ID"
    check cmp -s "$SELF" "$R$ALSA_SCRIPT"
    check cmp -s "$HELPER" "$ALSA_STORE/ua.js"
    check cmp -s "$HERE/alsa/session.sh" "$ALSA_STORE/alsa/session.sh"
    check test ! -e "$ALSA_STORE/alsa/trial.sh"
    check grep -Fxq "S=$ALSA_SCRIPT" "$HOOK"
    app_trace="activation-restart
profile-on
rediscover"
    if [ "$case_name" = app-delayed-route ]; then
        app_trace="$app_trace
route-change"
    fi
    app_trace="$app_trace
handback $app_expected_route
watch-start"
    if [ "$case_name" != app-missing-player ]; then
        app_trace="probe
$app_trace"
    fi
    check expect_trace "$app_trace"
    check test "$(sound_get)" = "$app_expected_route"
    case "$case_name" in
        app-hotplug)
            gate=$(stat -c '%i' "$ALSA_SESSION/gate.conf")
            printf '%s\n' unplugged > "$R/index"
            check test "$(alsa_app_status)" = armed
            printf '3\n' > "$R/index"
            check test "$(alsa_app_status)" = armed
            check test "$(stat -c '%i' "$ALSA_SESSION/gate.conf")" = "$gate"
            check test "$(grep -c restart "$R/trace")" = 1
            ;;
        app-output-restart)
            printf '3\n' > "$R/invocation"
            check test "$(alsa_app_status)" = 'stale audiooutputd invocation changed.'
            check test "$(grep -c restart "$R/trace")" = 1
            ;;
        app-pair-restart)
            printf '3\n' > "$R/pair-invocation"
            check test "$(alsa_app_status)" = 'stale audiod invocation changed.'
            ;;
        app-unreadable)
            : > "$R/unreadable-service"
            check test "$(alsa_app_status)" = 'recovery-needed Could not verify both audio services.'
            rm "$R/unreadable-service"
            ;;
        app-off-after-eligibility-change)
            : > "$R/ineligible-runtime"
            printf '# firmware configuration changed\n' >> "$stock"
            : > "$R/index"
            ;;
        app-deliberate-route)
            printf 'tv_speaker\n' > "$R/route"
            : > "$R/trace"
            ;;
        app-remembered-route)
            printf 'usb_speaker\n' > "$R/route"
            printf 'tv_speaker_external_arc\n' > "$PREV"
            ;;
        app-shared-deleted)
            rm -r "$DATA"
            rm "$OWNERS" "$HOOK"
            check test -f "$ALSA_RECORD"
            check test -f "$R$ALSA_SCRIPT"
            check test "$(alsa_app_status)" = 'recovery-needed Activation or restoration is incomplete.'
            # The legacy cleanup can remove DATA. The record still owns the native switch.
            mkdir "$DATA"
            ;;
        app-reboot)
            rm -r "$ALSA_RUNTIME"
            rm "$R/mounted"
            printf '%s\n' 'cdde1122-cdde-1122-cdde-cdde1122cdde' > "$R/proc/sys/kernel/random/uuid"
            printf 'external_arc\n' > "$R/route"
            check test -L "$alsa_link"
            check test "$(alsa_app_status)" = 'recovery-needed Boot changed or could not be verified.'
            check cmd_alsa_app reconcile
            check missing "$ALSA_RECORD"
            check missing "$ALSA_STORE"
            check missing "$alsa_link"
            check test "$(grep -c restart "$R/trace")" = 1
            return 0
            ;;
        app-replaced-link)
            rm "$alsa_link"
            printf 'user config\n' > "$alsa_link"
            if cmd_alsa_app off; then die "Removed someone else's configuration."; fi
            check grep -Fxq 'user config' "$alsa_link"
            check grep -Fxq '!ua_alsa_gate {}' "$ALSA_SESSION/gate.conf"
            check test -f "$ALSA_RECORD"
            return 0
            ;;
        app-other-owner)
            printf 'usb_speaker\n' > "$R/route"
            : > "$R/trace"
            printf 'app.tivibro.tv\n' >> "$OWNERS"
            ;;
        app-restore-uncertain)
            : > "$R/fail-restore"
            if cmd_alsa_app off; then die "Accepted a failed restoration restart."; fi
            if cmd_alsa_app off; then die "Retried an uncertain restoration."; fi
            check test "$(grep -c restore-restart "$R/trace")" = 1
            check test -f "$ALSA_RECORD"
            return 0
            ;;
    esac
    check cmd_alsa_app off
    case "$case_name" in
        app-delayed-off-route)
            check test "$(grep -c restore-restart "$R/trace")" = 1
            check test "$(tail -3 "$R/trace")" = 'restore-restart
route-change
handback external_arc'
            ;;
        app-other-owner)
            check test "$(owners)" = app.tivibro.tv
            check test -f "$ADDED"
            check test "$(sound_get)" = usb_speaker
            if grep -Eq 'handback|profile-off|watch-stop' "$R/trace"; then
                die "Off touched the other owner's output or native switch."
            fi
            ;;
        app-deliberate-route)
            check test "$(sound_get)" = tv_speaker
            if grep -q handback "$R/trace"; then die "Off replaced the manually selected Sound Out."; fi
            ;;
        app-remembered-route) check test "$(sound_get)" = tv_speaker_external_arc ;;
        app-speaker-start) check test "$(sound_get)" = tv_speaker ;;
        app-reboot) check test "$(grep -c restart "$R/trace")" = 1 ;;
        *) check test "$(sound_get)" = external_arc ;;
    esac
    check test "$(alsa_app_status)" = disabled
    check missing "$alsa_link"
    check missing "$ALSA_RECORD"
    check missing "$ALSA_STORE"
    check test -f "$ALSA_RUNTIME/lock"
)

for app_test in app-hotplug app-output-restart app-pair-restart app-unreadable app-deliberate-route app-generation-changed app-generation-missing \
    app-remembered-route app-prepared app-prepared-link app-interrupted-native app-activation-uncertain app-restart-deadline \
    app-reboot app-shared-deleted app-mixed app-updating app-conflict app-foreign-hook app-hook-replaced \
    app-native-changed app-runtime-after-restart app-off-after-eligibility-change app-probe-fails app-missing-player app-usb-start app-speaker-start app-delayed-route app-delayed-off-route app-restart-fallback app-replaced-link app-other-owner app-restore-uncertain; do
    app_case "$app_test"
    passed=$((passed + 1))
    printf 'ok   %s\n' "$app_test"
done
printf '%s ALSA lifecycle tests passed\n' "$passed"

for situation in earc usb fallback later-choice absent different native ambiguous foreign-link foreign-owner failed-restart readiness delayed-usb uninstalled storage-unavailable replaced updating; do
    (
        case_name="startup-$situation"
        setup_app "$case_name"
        check cmd_alsa_app on
        printf 'external_arc\n' > "$R/route"
        check cmd_alsa_app startup
        case "$situation" in
            usb|fallback|later-choice|absent|readiness)
                printf 'usb_speaker\n' > "$R/route"
                check alsa_save_sound_out
                check grep -Fxq 'A7P 1234:5678 usb_speaker' "$ALSA_STORE/startup"
                ;;
        esac
        # A same-boot hook call cannot replay activation, even with consent.
        check cmd_alsa_app reconcile
        check test "$(grep -c activation-restart "$R/trace")" = 1
        saved_startup=$(cat "$ALSA_STORE/startup")
        rm -r "$ALSA_RUNTIME"
        rm "$R/mounted"
        printf 'cdde1122-cdde-1122-cdde-cdde1122cdde\n' > "$R/proc/sys/kernel/random/uuid"
        : > "$R/rebooted"
        : > "$R/trace"
        case "$situation" in
            absent) : > "$R/index" ;;
            fallback|later-choice) printf 'external_arc\n' > "$R/route" ;;
            readiness) printf '%s\n' "$(( $(alsa_uptime) + 6 ))" > "$R/service-starting" ;;
            delayed-usb)
                : > "$R/index"
                printf '%s 2\n' "$(( $(alsa_uptime) + 7 ))" > "$R/usb-ready"
                ;;
            different) printf '5679\n' > "$R/sys/devices/trial/idProduct" ;;
            native) : > "$R/native-tuple" ;;
            ambiguous) printf '2\n3\n' > "$R/index" ;;
            foreign-link) rm "$alsa_link"; ln -s "$R/foreign" "$alsa_link" ;;
            foreign-owner) printf 'app.tivibro.tv\n' >> "$OWNERS" ;;
            failed-restart) : > "$R/fail-activation" ;;
            uninstalled|storage-unavailable|updating)
                rm -r "${APPS:?}/${APP_ID:?}"
                if [ "$situation" = storage-unavailable ]; then rm "$HBC_APP/appinfo.json"; fi
                if [ "$situation" = updating ]; then printf '999\n' > "$DATA/updating.$APP_ID"; fi
                ;;
            replaced) printf 'older app copy\n' > "$APPS/$APP_ID/assets/usb-audio.sh" ;;
        esac
        case "$situation" in
            uninstalled)
                check cmd_alsa_app reconcile
                check missing "$ALSA_STORE"
                check missing "$alsa_link"
                check missing "$HOOK"
                check test -z "$(owners)"
                check test "$(sound_get)" = external_arc
                if grep -Eq 'restart|probe' "$R/trace"; then die "Uninstall recovery requested activation or a restart."; fi
                exit 0 ;;
            storage-unavailable|replaced|updating)
                if cmd_alsa_app reconcile; then die "Unverified app was allowed to resume."; fi
                check test -f "$ALSA_RECORD"
                check test -f "$ALSA_STORE/startup"
                check test -f "$HOOK"
                check missing "$alsa_link"
                check test ! -s "$R/trace"
                exit 0 ;;
            different|native|ambiguous|foreign-link|foreign-owner|failed-restart)
                if cmd_alsa_app reconcile; then die "Unsafe startup accepted."; fi
                if [ "$situation" = failed-restart ]; then
                    (alsa_lock; check test "$(alsa_status)" = working)
                    case "$(alsa_status)" in recovery-needed*) ;; *) die "Abandoned activation appeared to be running." ;; esac
                    check cmd_alsa_app reconcile
                    check expect_trace 'probe
activation-restart'
                    if cmd_alsa_app off; then die "Retried an uncertain activation."; fi
                    check test "$(grep -c restart "$R/trace")" = 1
                elif [ "$situation" = foreign-link ]; then
                    check test "$(readlink "$alsa_link")" = "$R/foreign"
                    check test ! -s "$R/trace"
                elif [ "$situation" = foreign-owner ]; then
                    check grep -Fxq app.tivibro.tv "$OWNERS"
                    check test -L "$alsa_link"
                    check test ! -s "$R/trace"
                else
                    check missing "$alsa_link"
                    check test ! -s "$R/trace"
                fi
                exit 0
                ;;
        esac
        check cmd_alsa_app reconcile
        if [ "$situation" = absent ]; then
            check test "$(alsa_app_status)" = waiting
            check missing "$alsa_link"
            check expect_trace 'handback external_arc'
            printf '2\n' > "$R/index"
            check cmd_alsa_app reconcile
            check expect_trace 'handback external_arc'
            : > "$R/trace"
            check cmd_alsa_app resume
        fi
        check test "$(alsa_app_status)" = armed
        check cmd_alsa_app reconcile
        case "$situation" in
            earc|delayed-usb) route_trace='handback external_arc' ;;
            fallback) route_trace='select usb_speaker' ;;
            *) route_trace='' ;;
        esac
        startup_trace="probe
activation-restart
profile-on
rediscover"
        if [ -n "$route_trace" ]; then startup_trace="$startup_trace
$route_trace"; fi
        case "$situation" in
            delayed-usb) startup_trace="usb-ready
$startup_trace" ;;
            readiness) startup_trace='wait-ready
probe
activation-restart
pair-ready
profile-on
rediscover' ;;
        esac
        check expect_trace "$startup_trace
watch-start"
        check test "$(cat "$ALSA_STORE/startup")" = "$saved_startup"
        check test "$(cat "$PREV")" = external_arc
        case "$situation" in
            usb|fallback|readiness|absent) check test "$(sound_get)" = usb_speaker ;;
            later-choice) check test "$(sound_get)" = external_optical ;;
            *) check test "$(sound_get)" = external_arc ;;
        esac
        if [ "$situation" = earc ]; then
            # A second actual boot can still report the same kernel ID.
            check test "$(cat "$R/proc/sys/kernel/random/boot_id")" = 00000000-0000-0000-0000-000000000001
            rm -r "$ALSA_RUNTIME"
            rm "$R/mounted"
            printf 'eeff1122-eeff-1122-eeff-eeff1122eeff\n' > "$R/proc/sys/kernel/random/uuid"
            : > "$R/trace"
            check cmd_alsa_app reconcile
            check cmd_alsa_app reconcile
            check test "$(alsa_app_status)" = armed
            check expect_trace 'probe
activation-restart
profile-on
rediscover
handback external_arc
watch-start'
        fi
        check cmd_alsa_app off
        check missing "$ALSA_STORE/startup"
    ) || exit 1
    printf 'ok   startup-%s\n' "$situation"
done

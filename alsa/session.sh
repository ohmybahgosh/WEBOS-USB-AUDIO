# Sourced by usb-audio.sh for native ALSA compatibility.
# It uses the existing systemprofile and safe Sound Out handback functions.
# shellcheck shell=sh

alsa_home="$R/home/root"
alsa_link="$alsa_home/.asoundrc"
alsa_stock="$R/usr/share/alsa/alsa.conf"
alsa_exe="$R/usr/sbin/audiooutputd"
alsa_preload=/usr/lib/libsystrim.so.3
alsa_unit=audiooutputd.service
alsa_compat="$HERE/alsa/compat.sh"

alsa_uptime() (
    read -r uptime _ < "$R/proc/uptime" || return 1
    case "${uptime%%.*}" in ''|*[!0-9]*) return 1 ;; esac
    printf '%s\n' "${uptime%%.*}"
)

# One elapsed-time budget for each readiness condition and its reads.
alsa_wait() {
    if [ "$1" -eq 0 ]; then shift; "$@"; return; fi
    alsa_deadline=$(alsa_uptime) || return 1
    alsa_deadline=$((alsa_deadline + $1))
    shift
    while alsa_time=$(alsa_uptime) && [ "$alsa_time" -lt "$alsa_deadline" ]; do
        if "$@"; then unset alsa_deadline; return 0; fi
        sleep 1
    done
    unset alsa_deadline
    return 1
}

alsa_timed() (
    limit=5
    if [ -n "${alsa_deadline:-}" ]; then
        current=$(alsa_uptime) || return 1
        left=$((alsa_deadline - current))
        [ "$left" -gt 0 ] || return 1
        if [ "$left" -lt "$limit" ]; then limit=$left; fi
    fi
    timeout "$limit" "$@" < /dev/null
)

alsa_ctl() { alsa_timed systemctl "$@"; }

alsa_library() (
    lib=$(readlink -f "$R/usr/lib/libasound.so.2") || return 1
    case "${lib%/*}:${lib##*/}" in
        "$R/lib":libasound.so.2.*|"$R/usr/lib":libasound.so.2.*) ;;
        *) return 1 ;;
    esac
    [ -f "$lib" ] || return 1
    printf '%s\n' "$lib"
)

# Overlay mounts can report a different device number in maps. Prefer
# the kernel's mapped file references for every segment of the library.
alsa_map_matches() (
    segments=$(awk -v stem="$2" '{
        name = $6
        sub(/^.*\//, "", name)
        if (index(name, stem) == 1) {
            if (NF != 6 || $6 !~ /^\// || $1 !~ /^[0-9a-f]+-[0-9a-f]+$/) bad = 1
            print $1, $4, $5
            found = 1
        }
    }
    END {exit !(found && !bad)}' "$1") || return 1
    refs="${1%/*}/map_files"
    if [ -d "$refs" ]; then
        # A missing, inaccessible or different reference must not fall back.
        while read -r range _; do
            [ "$refs/$range" -ef "$3" ] || return 1
        done <<EOF_SEGMENTS
$segments
EOF_SEGMENTS
        return 0
    fi
    # Without map_files, require both conventional maps fields to match.
    [ ! -e "$refs" ] && [ ! -L "$refs" ] || return 1
    identity=$(stat -L -c '%d %i' "$3") || return 1
    read -r device inode <<EOF_IDENTITY
$identity
EOF_IDENTITY
    awk -v dev="$device" -v inode="$inode" '
        function unpad(hex) { sub(/^0+/, "", hex); return length(hex) ? hex : "0" }
        BEGIN {
            if (dev !~ /^[0-9]+$/ || dev > 4294967295 || inode !~ /^[1-9][0-9]*$/) exit 1
            major = sprintf("%x", int(dev / 256) % 4096)
            minor = sprintf("%x", int(dev / 1048576) * 256 + dev % 256)
        }
        {
            if (split($2, pair, ":") != 2 || length(pair[1]) == 0 || length(pair[2]) == 0 ||
                unpad(pair[1]) != major || unpad(pair[2]) != minor || "i" $3 != "i" inode) bad = 1
            found = 1
        }
        END { exit !(found && !bad) }
    ' <<EOF_SEGMENTS
$segments
EOF_SEGMENTS
)

# Check both sides of the restart dependency, including commands the
# loaded units would run even if their current executables are stock.
alsa_scope() (
    for unit in "$alsa_unit" audiod.service; do
        fields=$(alsa_ctl show "$unit" --all -p DropInPaths -p NeedDaemonReload \
            -p RequiredBy -p Requires -p BoundBy -p ConsistsOf -p PropagatesStopTo \
            -p ExecCondition -p ExecStartPre -p ExecStartPost -p ExecStop -p ExecStopPost -p Environment -p ExecStart) || return 1
        name=${unit%.service}
        printf '%s\n' "$fields" | awk -F= -v name="$name" -v preload="$alsa_preload" '
            function unsafe_loader(env, preload, item) {
                sub(/^[[:space:]]+/, "", env)
                while (match(env, /^("[^"]*"|[^[:space:]]+)/)) {
                    item = substr(env, 1, RLENGTH)
                    env = substr(env, RLENGTH + 1)
                    sub(/^[[:space:]]+/, "", env)
                    gsub(/^"|"$/, "", item)
                    if (item ~ /^LD_(PRELOAD|AUDIT)=./ && item != "LD_PRELOAD=" preload) return 1
                }
                return 0
            }
            { value[$1] = substr($0, length($1) + 2) }
            END {
                if (!("DropInPaths" in value) || !("BoundBy" in value) ||
                    !("ConsistsOf" in value) || !("PropagatesStopTo" in value) || !("RequiredBy" in value) ||
                    value["DropInPaths"] != "" || value["NeedDaemonReload"] != "no" ||
                    value["BoundBy"] != "" || value["ConsistsOf"] != "" ||
                    value["PropagatesStopTo"] != "" || value["ExecCondition"] != "" || value["ExecStartPre"] != "" ||
                    value["ExecStartPost"] != "" || value["ExecStop"] != "" || value["ExecStopPost"] != "") exit 1
                if (split(value["ExecStart"], command, /[{][[:space:]]*path=/) != 2 ||
                    command[2] !~ ("^/usr/sbin/" name "[[:space:];]")) exit 1
                if (name == "audiooutputd")
                    exit !(value["RequiredBy"] == "audiod.service" &&
                        !unsafe_loader(value["Environment"], preload))
                exit !(value["RequiredBy"] == "" && (" " value["Requires"] " ") ~ / audiooutputd[.]service /)
            }' || return 1
    done
)

alsa_valid_invocation() {
    case "$1" in *[!0-9a-f]*|00000000000000000000000000000000) return 1 ;; esac
    [ "${#1}" = 32 ]
}

alsa_service_identity() (
    fields=$(alsa_ctl show "$1" -p MainPID -p InvocationID -p ActiveState) || return 1
    printf '%s\n' "$fields" | grep -qx ActiveState=active || return 1
    pid=$(printf '%s\n' "$fields" | sed -n 's/^MainPID=//p')
    invocation=$(printf '%s\n' "$fields" | sed -n 's/^InvocationID=//p')
    case "$pid" in ''|0|1|*[!0-9]*) return 1 ;; esac
    alsa_valid_invocation "$invocation" && printf '%s %s\n' "$pid" "$invocation"
)

alsa_running() (
    identity=$(alsa_service_identity "$alsa_unit") || return 1
    pair=$(alsa_service_identity audiod.service) || return 1
    pid=${identity% *}
    # shellcheck disable=SC2153 # AUDIOD is the stock path from usb-audio.sh.
    [ "$R/proc/${pair% *}/exe" -ef "$AUDIOD" ] && [ "$R/proc/$pid/exe" -ef "$alsa_exe" ] &&
        generation=$(alsa_boot_generation) || return 1
    printf '%s %s %s %s\n' "$pid" "${identity#* }" "$generation" "${pair#* }"
)

# Only activation needs the daemon to load and use our conversion rule.
alsa_activation_runtime() (
    read -r pid invocation _ <<EOF_ACTIVATION
$1
EOF_ACTIVATION
    proc="$R/proc/$pid"
    view="$proc/root"
    awk '$1 == "Uid:" && $5 == 0 {root=1} END {exit !root}' "$proc/status" &&
        lib=$(alsa_library) && alsa_map_matches "$proc/maps" libasound.so "$lib" || return 1
    if [ -z "${2:-}" ]; then
        [ "$view$alsa_home" -ef "$alsa_home" ] && [ "$view$ALSA_RUNTIME" -ef "$ALSA_RUNTIME" ] || return 1
    fi
    preload=$(tr '\000' '\n' < "$proc/environ" | awk -F= -v id="$invocation" -v preload="$alsa_preload" '
        $1 ~ /^(HOME|INVOCATION_ID|XDG_CONFIG_HOME|ALSA_CONFIG_(DIR|PATH)|LD_(PRELOAD|AUDIT))$/ {
            if (seen[$1]++) exit 1
            if ($0 == "HOME=/home/root") home=1
            else if ($0 == "INVOCATION_ID=" id) invocation=1
            else if ($0 == "LD_PRELOAD=" preload) print preload
            else if ($0 !~ /^(XDG_CONFIG_HOME=(\/home\/root\/\.config)?|ALSA_CONFIG_DIR=\/usr\/share\/alsa|ALSA_CONFIG_PATH=\/usr\/share\/alsa\/alsa\.conf|LD_PRELOAD=|LD_AUDIT=)$/) exit 1
        }
        END { if (!home || !invocation) exit 1 }') || return 1
    if [ -n "$preload" ]; then
        preload=$(readlink -f "$R$preload") && alsa_map_matches "$proc/maps" libsystrim.so "$preload" || return 1
    fi
    alsa_config_clear "$view" "${2:-}"
)

# Use the manager's clock, and wait out its checked rate limit once.
alsa_quiet() (
    node=$(find_node) || return 1
    delay=0
    for unit in "$alsa_unit" audiod.service; do
        fields=$(alsa_ctl show "$unit" -p ActiveState -p ActiveEnterTimestampMonotonic \
            -p StartLimitIntervalUSec -p StartLimitBurst) || return 1
        current=$("$node" -e 'var t = process.hrtime(); console.log(t[0]*1000000 + Math.floor(t[1]/1000));') || return 1
        wait=$(printf '%s\n' "$fields" | awk -F= -v now="$current" '
            { field[$1] = $2 }
            END {
                since = field["ActiveEnterTimestampMonotonic"]
                interval = field["StartLimitIntervalUSec"]
                burst = field["StartLimitBurst"]
                if (field["ActiveState"] != "active" || burst !~ /^[0-9]+$/ ||
                    since !~ /^[1-9][0-9]*$/ || since > now) exit 1
                if (interval == "0") seconds = 0
                else if (interval ~ /^[0-9]+ms$/) seconds = (interval + 999) / 1000
                else if (interval ~ /^[0-9]+s$/) seconds = interval + 0
                else exit 1
                if (seconds > 30) exit 1
                wait = (seconds && burst) ? int(seconds) + 1 - int((now - since) / 1000000) : 0
                print (wait > 0 ? wait : 0)
            }') || return 1
        if [ "$wait" -gt "$delay" ]; then delay=$wait; fi
    done
    if [ "$delay" -gt 0 ]; then sleep "$delay"; fi
)

alsa_dir_ok() {
    [ ! -L "$1" ] && [ -d "$1" ] || return 1
    case "$(stat -c '%u %a' "$1")" in
        "0 700"|"0 711"|"0 750"|"0 755") return 0 ;;
        *) return 1 ;;
    esac
}

# Check /tmp without writing to it. An existing private parent or lock
# must already have the expected ownership and mode.
alsa_runtime_ok() (
    [ ! -L "$R/tmp" ] && [ -d "$R/tmp" ] &&
    [ "$(stat -c '%u %a' "$R/tmp")" = "0 1777" ] &&
    awk -v path="$R/tmp" '$2 == path { ok=($3 == "tmpfs" && $4 ~ /(^|,)rw(,|$)/) } END {exit !ok}' "$MOUNTS" ||
        return 1
    if [ ! -e "$ALSA_RUNTIME" ] && [ ! -L "$ALSA_RUNTIME" ]; then return 0; fi
    [ ! -L "$ALSA_RUNTIME" ] && [ -d "$ALSA_RUNTIME" ] &&
    [ "$(stat -c '%u %a' "$ALSA_RUNTIME")" = "0 700" ] &&
        alsa_private_file "$ALSA_RUNTIME/lock"
)

alsa_legacy_present() {
    if [ -e "$ALSA_LEGACY_SESSION" ] || [ -L "$ALSA_LEGACY_SESSION" ]; then return 0; fi
    [ -L "$alsa_link" ] || return 1
    case "$(readlink "$alsa_link")" in
        "$ALSA_LEGACY_SESSION"/*) return 0 ;;
        *) return 1 ;;
    esac
}

# Independently reviewed C3 master, system config and PulseAudio includes.
alsa_reviewed_c3() {
    printf '%s ' \
        fbcae1033c90a32bbda2d88296ba104ee0527dcbe2fec4380b1cee65f895b89c \
        a470cba89b214c332250fefd4c6c0a17b9d7dcb2af31d3fd5df7f40997e0736b \
        30c4fecdd487d78cb00e086b717a8fb1bee4965de30280a269aee4d6c85a5d91
    printf '%s\n' 89d452a26c518fec74ed8b9420d772424bad01051c345ce5c2fd5deb76653234
}

alsa_hash_matches() {
    [ -f "$1" ] && [ "$(sha256sum "$1" | awk '{print $1}')" = "$2" ]
}

# Verify the effective stock files in the loader's filesystem view.
# Check the generated link and its gate directly after the restart.
alsa_config_clear() (
    view=${1:-}
    if [ -n "${2:-}" ]; then
        [ "$(readlink "$view$alsa_link")" = "$2" ] && [ "$view$2" -ef "$2" ] &&
            [ "$view$ALSA_SESSION/gate.conf" -ef "$ALSA_SESSION/gate.conf" ] || return 1
    elif [ -e "$view$alsa_link" ] || [ -L "$view$alsa_link" ]; then return 1
    fi
    for path in "$alsa_home/.config/alsa" "$R/usr/etc/asound.conf"; do
        [ ! -e "$view$path" ] && [ ! -L "$view$path" ] || return 1
    done
    read -r master system pulse default <<EOF_PROFILE
$(alsa_reviewed_c3)
EOF_PROFILE
    alsa_hash_matches "$view$alsa_stock" "$master" &&
        [ ! -L "$view$R/etc/asound.conf" ] && alsa_hash_matches "$view$R/etc/asound.conf" "$system" || return 1
    pulse_dir='' default_dir=''
    for dir in "$view$R/var/lib/alsa/conf.d" "$view$R/usr/etc/alsa/conf.d" "$view$R/etc/alsa/conf.d"; do
        [ ! -L "$dir" ] || return 1
        for entry in "$dir"/* "$dir"/.[!.]* "$dir"/..?*; do
            if [ ! -e "$entry" ] && [ ! -L "$entry" ]; then continue; fi
            name=${entry##*/}
            case "$name" in
                50-pulseaudio.conf) [ -z "$pulse_dir" ] || return 1; pulse_dir=$dir hash=$pulse ;;
                99-pulseaudio-default.conf) [ -z "$default_dir" ] || return 1; default_dir=$dir hash=$default ;;
                *) return 1 ;;
            esac
            target="$R/usr/share/alsa/alsa.conf.d/$name"
            link=$(readlink "$entry") || return 1
            # Resolve absolute links in the daemon's root, not the caller's.
            case "$link" in
                /*) [ "$link" = "$target" ] || return 1 ;;
                *) [ "$entry" -ef "$view$target" ] || return 1 ;;
            esac
            [ ! -L "$view$target" ] && alsa_hash_matches "$view$target" "$hash" || return 1
        done
    done
    [ -n "$pulse_dir" ] && [ "$pulse_dir" = "$default_dir" ]
)

alsa_idle_native() {
    idle_owner=''
    case "${1:-}" in
        recovery-hook|startup)
            alsa_app_hook_owned && [ "$(sp_mount_layout "$SP_SRC-$app_nonce")" = clear ] || return 1
            if [ "$1" = startup ]; then idle_owner=$app_owner; fi ;;
        *) [ ! -e "$HOOK" ] && [ ! -L "$HOOK" ] || return 1 ;;
    esac
    # After the restart LG can choose a fallback. Routing is reconciled
    # after arming, separately from native switch ownership.
    [ "$MODE" = profile ] && [ "$(owners)" = "$idle_owner" ] &&
    ! copying && ! copy_pid >/dev/null && ! watch_pid >/dev/null &&
        sp_live && [ -z "$LIVE" ]
}

alsa_find_index() {
    usb_playback_entries | awk 'NR == 1 { card=$1 }
        END { if (NR != 1 || card !~ /^([0-9]|[1-9][0-9])$/) exit 1; print card }'
}

alsa_endpoint() {
    [ "$(alsa_find_index)" = "$alsa_index" ] &&
        sh "$alsa_compat" endpoint "$alsa_card" "$alsa_index"
}

alsa_endpoint_key() (
    usb=$(printf '%s\n' "$1" | awk 'END {print}')
    case "$usb" in "$R/sys/devices/"*) ;; *) return 1 ;; esac
    read -r vendor < "${usb%/*}/idVendor" && read -r product < "${usb%/*}/idProduct" || return 1
    printf '%s %s:%s\n' "$alsa_card" "$vendor" "$product" |
        grep -E '^[A-Za-z0-9_-]{1,15} [0-9a-f]{4}:[0-9a-f]{4}$'
)

# Keep both the file write and rename within the private runtime directory.
alsa_gate() {
    if ! (set -C; sh "$alsa_compat" "$@" > "$ALSA_SESSION/gate.new"); then return 1; fi
    mv -f "$ALSA_SESSION/gate.new" "$ALSA_SESSION/gate.conf"
}

alsa_owned_link() {
    [ -L "$alsa_link" ] && [ "$(readlink "$alsa_link")" = "$1" ]
}

alsa_disarm_session() { rm -f "$ALSA_SESSION/gate.new" && alsa_gate disarm; }

# Observe the verified pair, optionally requiring both invocations to change.
alsa_observe_pair() {
    alsa_seen=$(alsa_running) || return 1
    [ "$#" -gt 0 ] || return 0
    read -r _ old_id old_boot old_audiod <<EOF_OLD
$1
EOF_OLD
    read -r _ new_id new_boot new_audiod <<EOF_NEW
$alsa_seen
EOF_NEW
    [ "$old_boot" = "$new_boot" ] && [ "$old_id" != "$new_id" ] && [ "$old_audiod" != "$new_audiod" ]
}

alsa_read_route() {
    observed_route=$(sound_get)
    [ -n "$observed_route" ] || return 1
    alsa_route=$observed_route
}

alsa_pick_endpoint() {
    [ -r "$ASOUND/cards" ] || return 1
    alsa_index=$(alsa_find_index) && alsa_card=$(cat "$ASOUND/card$alsa_index/id") &&
        alsa_target=$(alsa_endpoint)
}

alsa_check_start() {
    [ ! -e "$ALSA_SESSION" ] && [ ! -L "$ALSA_SESSION" ] || die "An ALSA session needs restoration."
    alsa_dir_ok "$R/home" && alsa_dir_ok "$alsa_home" && [ ! -e "$alsa_link" ] && [ ! -L "$alsa_link" ] ||
        die "The stock ALSA paths are unavailable or custom ALSA configuration exists."
    alsa_wait 10 alsa_read_route || die "Select a working non-USB Sound Out first."
    alsa_previous=$alsa_route
    case "$alsa_previous" in
        ''|*[!A-Za-z0-9_]*|*usb*)
            if [ "${1:-}" != startup ] || [ "$alsa_previous" != usb_speaker ] ||
                [ "$startup_route" != usb_speaker ]; then die "Select a working non-USB Sound Out first."; fi
            ;;
    esac
    alsa_idle_native "${1:-}" || die "Start with native USB and the copier off, no shared users, and the starting Sound Out still selected."
    alsa_service_ready || die "The audio services did not become ready before the restart deadline."
    case "$(command -v aplay)" in
        "$R/usr/bin/aplay"|"$R/bin/aplay")
            if ! alsa_config_clear || ! sh "$alsa_compat" probe "$alsa_card" "$alsa_index"; then
                say "The playback probe could not confirm conversion.  Continuing with experimental ALSA."
            fi
            ;;
        *) say "The playback probe could not confirm conversion.  Continuing with experimental ALSA." ;;
    esac
    alsa_quiet || die "Could not establish audio service restart readiness."
    alsa_checked_key=$(alsa_endpoint_key "$alsa_target" 2>/dev/null) || alsa_checked_key=''
}

alsa_service_ready() {
    alsa_wait 20 alsa_observe_pair && alsa_old=$alsa_seen
}

alsa_nonce() {
    nonce=$(tr -d '\n-' < "$R/proc/sys/kernel/random/uuid")
    case "$nonce" in ''|*[!0-9a-f]*) return 1 ;; esac
    [ "${#nonce}" = 32 ] && printf '%s\n' "$nonce"
}

# Both transactions verify the loaded restart scope after waiting.
alsa_before_restart() { alsa_scope && alsa_invocations_match "$alsa_old"; }

# A running libasound may ignore a late user link. Publish it inert before
# restart. See docs/development/findings.md#playback-and-configuration.
alsa_publish() {
    if ! alsa_activation_runtime "$alsa_old" || ! alsa_before_restart; then
        die "The audio services or ALSA configuration changed before publication."
    fi
    if [ "$(alsa_endpoint)" != "$alsa_target" ] || ! alsa_idle_native "$1" ||
        { [ "$1" = recovery-hook ] && [ "$(sound_get)" != "$alsa_previous" ]; }; then
        die "The services, configuration, output or endpoint changed during preflight."
    fi
    if ! alsa_gate disarm ||
        ! sh "$alsa_compat" config "$alsa_card" "$ALSA_SESSION/gate.conf" > "$alsa_override" ||
        ! ln -sT "$alsa_override" "$alsa_link"; then
        die "Could not publish the owned ALSA link."
    fi
    if ! alsa_owned_link "$alsa_override" || [ "$(alsa_endpoint)" != "$alsa_target" ]; then
        die "The audio services or USB endpoint changed before restart."
    fi
}

alsa_restart_pair() {
    alsa_invocations_match "$1" &&
        alsa_ctl restart "$alsa_unit" --no-block >/dev/null &&
        alsa_wait 30 alsa_observe_pair "$1" && printf '%s\n' "$alsa_seen"
}

alsa_authorize_active() {
    read -r _ alsa_invocation _ alsa_pair_invocation <<EOF_ACTIVE
$alsa_active
EOF_ACTIVE
    if [ "${1:-}" = startup ] && [ "$(alsa_endpoint_key "$alsa_target")" != "$startup_card $startup_usb" ]; then
        die "The startup USB endpoint changed."
    fi
    if [ "$(alsa_endpoint)" != "$alsa_target" ] || ! alsa_idle_native "$@" || ! alsa_owned_link "$alsa_override" ||
        ! alsa_invocations_match "$alsa_active" ||
        ! alsa_gate authorize "$alsa_invocation" "$alsa_card"; then
        die "Activation changed before the native USB switch."
    fi
}

# The already-connected C3 endpoint could stay greyed out until a new add.
# This one verified add is for activation. LG handles later replug.
alsa_discover_active() {
    alsa_path=$(printf '%s\n' "$alsa_target" | awk 'END {print}')
    if ! alsa_owned_link "$alsa_override" || [ "$(alsa_endpoint)" != "$alsa_target" ] ||
        ! alsa_invocations_match "$alsa_active" ||
        ! alsa_timed udevadm trigger --action=add "$alsa_path"; then
        die "Targeted USB rediscovery did not complete."
    fi
}

alsa_route_changed() { alsa_read_route && [ "$alsa_route" != "$1" ]; }

alsa_restore_route() {
    desired=$alsa_previous
    if [ "$1" = startup ]; then desired=$startup_route; fi
    # LG can choose Sound Out after udev returns.
    # See docs/development/findings.md#restart-discovery-and-sound-out.
    alsa_route=''
    alsa_wait 8 alsa_route_changed "$2" || :
    [ -n "$alsa_route" ] || return 1
    [ "$alsa_route" != "$desired" ] || return 0
    # Preserve a different non-USB choice made after the snapshot.
    [ "$alsa_route" = "$2" ] || [ "$alsa_route" = usb_speaker ] || return 0
    if [ "$desired" = usb_speaker ]; then
        [ "$(alsa_endpoint)" = "$alsa_target" ] && sound_set "$desired"
    else
        sound_handback "$desired"
    fi
}

alsa_usb_route() { alsa_read_route && is_usb "$alsa_route"; }

alsa_handback() {
    alsa_route=''
    if [ "${1:-}" = after-restart ]; then
        # LG can fall back to USB after systemd reports both services active.
        alsa_wait 8 alsa_usb_route || :
    else
        alsa_wait 10 alsa_read_route || return 1
    fi
    [ -n "$alsa_route" ] && lg_handback require-output "$app_output" "$alsa_route"
}

# The pair has passed a full inspection at this transition. Check that
# neither service has been replaced while publishing or rediscovering.
alsa_invocations_match() (
    read -r pid invocation generation pair <<EOF_SNAPSHOT
$1
EOF_SNAPSHOT
    [ "$generation" = "$(alsa_boot_generation)" ] &&
        [ "$(alsa_service_identity "$alsa_unit")" = "$pid $invocation" ] &&
        [ "$(alsa_status_invocation audiod.service)" = "$pair" ]
)

# Share the existing route and profile operations, with elapsed deadlines
# for their acknowledgements only inside the ALSA transaction.
alsa_bound_luna() {
    # shellcheck disable=SC2329 # The app's routing and profile helpers call these.
    luna() { alsa_timed "$LUNA" "$@"; }
    # shellcheck disable=SC2329
    sound_wait() { alsa_wait 10 sound_selected "$1"; }
    # shellcheck disable=SC2329
    sp_wait() { alsa_wait "${UA_SP_WAIT:-10}" sp_matches "$1"; }
}

alsa_lock() {
    alsa_runtime_ok || die "The private ALSA runtime under /tmp is unavailable."
    if [ ! -d "$ALSA_RUNTIME" ]; then
        (
            staged=$(mktemp -d "$R/tmp/.ua-alsa.XXXXXXXX") || exit 1
            trap 'rm -f "$staged/lock" "$staged/generation"; rmdir "$staged" 2>/dev/null || :' EXIT
            (umask 077; : > "$staged/lock") && alsa_create_generation "$staged" &&
                mv -T "$staged" "$ALSA_RUNTIME" 2>/dev/null
        ) || :
    fi
    alsa_runtime_ok && [ -d "$ALSA_RUNTIME" ] || die "The private ALSA runtime under /tmp is unavailable."
    exec 9>>"$ALSA_RUNTIME/lock"
    flock -n 9 || die "Another ALSA operation holds the lock."
    alsa_boot_generation >/dev/null || die "The ALSA runtime generation could not be verified."
}

# Status uses the existing lock without creating files or waiting.
alsa_lock_busy() (
    [ -f "$ALSA_RUNTIME/lock" ] && alsa_runtime_ok || return 1
    exec 8<"$ALSA_RUNTIME/lock"
    flock -n 8
    [ "$?" -eq 1 ]
)

# Persistent state owns one generated link and identifies the last restart
# boundary. The gate, invocation pair and override are per-boot.
alsa_private_file() {
    [ ! -L "$1" ] && [ -f "$1" ] && [ "$(stat -c '%u %a' "$1")" = "0 600" ]
}

alsa_app_hook_owned() {
    [ ! -L "$HOOK" ] && [ -f "$HOOK" ] &&
        [ "$(stat -c '%u %a' "$HOOK")" = "0 755" ] &&
        hook_body "$ALSA_SCRIPT" "${ALSA_SCRIPT%/*}/boot.log" | cmp -s - "$HOOK"
}

alsa_app_read() {
    [ ! -e "$ALSA_OLD_RECORD" ] && [ ! -L "$ALSA_OLD_RECORD" ] &&
        alsa_dir_ok "$ALSA_STORE" && [ "$(stat -c '%a' "$ALSA_STORE")" = 700 ] &&
        alsa_private_file "$ALSA_RECORD" &&
        read -r app_nonce app_boot app_phase app_owner app_output extra < "$ALSA_RECORD" || return 1
    case "$app_nonce" in *[!0-9a-f]*) return 1 ;; esac
    case "$app_owner" in ssh|"$APP_ID") ;; *) return 1 ;; esac
    case "$app_output" in ''|*[!A-Za-z0-9_]*|*usb*) return 1 ;; esac
    [ "${#app_nonce}" = 32 ] && [ -z "$extra" ] &&
        [ "$app_boot" = "g${app_boot#g}" ] && alsa_valid_invocation "${app_boot#g}" &&
        [ "$(cat "$ALSA_RECORD")" = "$app_nonce $app_boot $app_phase $app_owner $app_output" ] || return 1
    case "$app_phase" in prepared|activating|loaded|native|ready|waiting|restoring|restored) ;; *) return 1 ;; esac
    alsa_override="$ALSA_SESSION/override.$app_nonce.conf"
}

alsa_app_phase() {
    alsa_private_file "$ALSA_RECORD" || return 1
    tmp=$(mktemp "${ALSA_RECORD%/*}/.alsa-compat.XXXXXX") || return 1
    if ! printf '%s\n' "$app_nonce $app_boot $1 $app_owner $app_output" > "$tmp" || ! mv -f "$tmp" "$ALSA_RECORD"; then
        rm -f "$tmp"
        return 1
    fi
    app_phase=$1
    sync
}

alsa_startup_read() {
    alsa_private_file "$ALSA_STORE/startup" &&
        read -r startup_card startup_usb startup_route extra < "$ALSA_STORE/startup" || return 1
    case "$startup_route" in ''|*[!A-Za-z0-9_]*) return 1 ;; esac
    [ -z "$extra" ] && printf '%s %s\n' "$startup_card" "$startup_usb" |
        grep -Eq '^[A-Za-z0-9_-]{1,15} [0-9a-f]{4}:[0-9a-f]{4}$'
}

alsa_startup_write() {
    case "$1" in ''|*[!A-Za-z0-9_]*) return 1 ;; esac
    [ ! -e "$ALSA_STORE/startup.new" ] && [ ! -L "$ALSA_STORE/startup.new" ] &&
        write_file "$ALSA_STORE/startup" "$startup_card $startup_usb $1"
}

alsa_shared_compatible() (
    shared="$DATA/usb-audio.sh"
    peer="$APPS/app.tivibro.tv"
    if [ -e "$shared" ] || [ -L "$shared" ]; then
        cmp -s "$shared" "$SELF" || die "The shared USB Audio script is incompatible with ALSA recovery."
    fi
    if [ -e "$peer" ] || [ -L "$peer" ]; then
        cmp -s "$peer/assets/usb-audio.sh" "$SELF" || die "The installed TiviBro script is incompatible with ALSA recovery."
    fi
)

# External uninstall and shared-state cleanup can remove recovery inputs.
# See docs/development/findings.md#boot-ownership-and-recovery.
alsa_stage_recovery() (
    alsa_shared_compatible || return 1
    alsa_dir_ok "${ALSA_STORE%/*}" || return 1
    [ ! -e "$ALSA_STORE" ] && [ ! -L "$ALSA_STORE" ] || die "Review the existing ALSA recovery directory."
    staging=$(mktemp -d "$ALSA_STORE.new.XXXXXX") || return 1
    if mkdir "$staging/alsa" && cp "$SELF" "$HELPER" "$staging/" &&
        cp "$HERE/alsa/session.sh" "$alsa_compat" "$staging/alsa/" &&
        printf '%s\n' "$app_nonce $app_boot prepared $app_owner $app_output" > "$staging/record"; then
        if mv -T "$staging" "$ALSA_STORE"; then return 0; fi
    fi
    rm -f "$staging/record" "$staging/alsa/session.sh" "$staging/alsa/compat.sh" "$staging/usb-audio.sh" "$staging/ua.js"
    rmdir "$staging/alsa" "$staging" 2>/dev/null
    return 1
)

# The C3 kernel boot ID repeated across real reboots. Tie the generation
# to the protected tmpfs lifetime. Keep the separate expiry checks below.
alsa_create_generation() (
    token=$(alsa_nonce) && alsa_valid_invocation "$token" || return 1
    umask 077
    (set -C; printf 'g%s\n' "$token" > "$1/generation")
)

alsa_boot_generation() (
    [ -d "$ALSA_RUNTIME" ] && alsa_runtime_ok && alsa_private_file "$ALSA_RUNTIME/generation" &&
        read -r token < "$ALSA_RUNTIME/generation" &&
        [ "$token" = "g${token#g}" ] && alsa_valid_invocation "${token#g}" &&
        [ "$(cat "$ALSA_RUNTIME/generation")" = "$token" ] &&
        printf '%s\n' "$token"
)

# A regenerated runtime alone must not override signs of a live session.
alsa_expired_session() {
    [ "$MODE" = profile ] && [ ! -e "$ALSA_SESSION" ] && [ ! -L "$ALSA_SESSION" ] &&
        [ "$(sp_mount_layout "$SP_SRC-$app_nonce")" = clear ] &&
        sp_live && [ -z "$LIVE" ] || return 1
    if [ -e "$alsa_link" ] || [ -L "$alsa_link" ]; then
        [ ! -e "$alsa_link" ] && alsa_owned_link "$alsa_override"
        return
    fi
}

alsa_app_shared_files() {
    if [ -e "$DATA" ] || [ -L "$DATA" ]; then alsa_dir_ok "$DATA" || return 1; fi
    for file in "$OWNERS" "$ADDED" "$PREV"; do
        if [ -L "$file" ] || { [ -e "$file" ] && [ ! -f "$file" ]; } ||
            [ -e "$file.new" ] || [ -L "$file.new" ]; then return 1; fi
    done
}

alsa_app_files() {
    alsa_dir_ok "$ALSA_SESSION" && [ "$(stat -c '%a' "$ALSA_SESSION")" = 700 ] || return 1
    for file in "$ALSA_SESSION"/* "$ALSA_SESSION"/.[!.]* "$ALSA_SESSION"/..?*; do
        if [ ! -e "$file" ] && [ ! -L "$file" ]; then continue; fi
        case "$file" in
            "$alsa_override"|"$ALSA_SESSION"/gate.conf|"$ALSA_SESSION"/gate.new|"$ALSA_SESSION"/armed|"$ALSA_SESSION"/armed.new|"$ALSA_SESSION"/target)
                alsa_private_file "$file" || return 1 ;;
            *) return 1 ;;
        esac
    done
}

alsa_app_start_failed() {
    if alsa_app_files; then alsa_disarm_session || :; fi
    say "ALSA activation did not finish.  Select a working Sound Out if needed, then review status and run off --accept-audio-restarts."
}

alsa_app_select() {
    alsa_recovery_pending && die "ALSA compatibility needs Off or recovery before enabling it again."
    if [ -n "$(owners)" ] || copying || copy_pid >/dev/null; then
        die "Turn off the active USB Audio backend before selecting ALSA compatibility."
    fi
    [ "$(sp_mount_layout "$SP_SRC")" = clear ] ||
        die "Existing systemprofile mounts could not be established as ours."
    alsa_wait 12 alsa_pick_endpoint || die "Connect exactly one USB playback endpoint for ALSA compatibility."
    if [ "${alsa_target%%'
'*}" = native ]; then
        [ "$(alsa_endpoint)" = "$alsa_target" ] || die "The USB endpoint changed before native selection."
        cmd_on "$app_owner" lg
        return
    fi
    alsa_lock
    alsa_bound_luna
    alsa_recovery_pending && die "ALSA compatibility needs Off or recovery before enabling it again."
    [ "$(sp_mount_layout "$SP_SRC")" = clear ] ||
        die "Existing systemprofile mounts could not be established as ours."
    alsa_check_start
    alsa_app_shared_files || die "Unrecognized shared USB Audio files."
    if [ -e "$ADDED" ] || [ -L "$ADDED" ]; then die "Restore the previous USB Audio state first."; fi
    if [ -e "$HOOK" ] || [ -L "$HOOK" ] || [ -e "$HOOK.new" ] || [ -L "$HOOK.new" ]; then
        die "Review the existing USB Audio startup hook before enabling ALSA compatibility."
    fi
    secure_data || die "Could not open shared USB Audio data."
    note_prev && [ "$(cat "$PREV")" = "$alsa_previous" ] || die "Could not remember the starting Sound Out."
    app_nonce=$(alsa_nonce) || die "Could not identify this ALSA session."
    app_boot=$(alsa_boot_generation) || die "Could not identify this boot."
    app_output=$alsa_previous
    if ! alsa_stage_recovery || ! sync; then die "Could not save the ALSA recovery copy and ownership."; fi
    app_phase=prepared
    if alsa_update_busy; then die "An app update is in progress.  Recover with explicit Off once it finishes."; fi
    hook_write "$ALSA_SCRIPT" "${ALSA_SCRIPT%/*}/boot.log" || die "Could not install the recovery startup hook."
    alsa_override="$ALSA_SESSION/override.$app_nonce.conf"
    alsa_app_arm recovery-hook
}

alsa_app_arm() {
    mkdir "$ALSA_SESSION" || die "Could not create the private ALSA session."
    trap alsa_app_start_failed EXIT
    trap 'exit 1' HUP INT TERM
    alsa_publish "$1"
    alsa_app_phase activating || die "Could not save ALSA restart intent."
    alsa_active=$(alsa_restart_pair "$alsa_old") || die "Could not verify the activation restart."
    # Record the completed restart before conversion checks so Off can recover.
    alsa_app_phase loaded || die "Could not save the verified activation restart."
    alsa_activation_runtime "$alsa_active" "$alsa_override" ||
        die "The stock audio service or restart scope could not be verified."
    alsa_authorize_active "$1"
    alsa_app_phase native || die "Could not record native USB ownership."
    if ! write_file "$ADDED" 1 || ! owner_add "$app_owner" || ! sp_on "$SP_SRC-$app_nonce"; then
        die "Could not enable native USB for the compatibility owner."
    fi
    route_before_add=$(sound_get)
    alsa_discover_active
    if ! alsa_restore_route "$1" "$route_before_add"; then
        alsa_handback ||
            die "Could not verify stock Sound Out after restoration."
        say "Could not restore the selected Sound Out.  Choose an output in LG settings."
    fi
    if ! alsa_invocations_match "$alsa_active"; then
        die "An audio service changed during USB rediscovery."
    fi
    write_file "$ALSA_SESSION/armed" "$alsa_card $alsa_invocation $alsa_pair_invocation auto" ||
        die "Could not record the active ALSA gate."
    if [ -n "$alsa_checked_key" ] && [ "$(alsa_endpoint_key "$alsa_target" 2>/dev/null)" = "$alsa_checked_key" ]; then
        printf '%s\n' "$alsa_checked_key" > "$ALSA_SESSION/target" || return 1
    fi
    if [ "$1" = startup ]; then alsa_app_phase ready || return 1; fi
    trap - EXIT HUP INT TERM
    watch_start "$ALSA_STORE/usb-audio.sh" 9>&-
    say "Native USB with ALSA compatibility is armed."
}

alsa_startup_bundle() (
    alsa_recovery_copy || return 1
    for file in usb-audio.sh ua.js alsa/session.sh alsa/compat.sh; do
        cmp -s "$1/$file" "$ALSA_STORE/$file" || return 1
    done
)

alsa_app_startup_consent() {
    if ! alsa_startup_bundle "$HERE" ||
        ! alsa_app_hook_owned || [ "$(alsa_app_status)" != armed ] ||
        ! alsa_app_read || [ "$app_phase" != native ] || ! sp_live || [ -z "$LIVE" ] ||
        [ "$(sp_mount_layout "$SP_SRC-$app_nonce")" != bound ] ||
        [ -e "$ALSA_STORE/startup" ] || [ -L "$ALSA_STORE/startup" ]; then
        die "Start a new verified ALSA session before granting startup consent."
    fi
    alsa_index=$(alsa_find_index) && alsa_card=$(cat "$ASOUND/card$alsa_index/id") &&
        snapshot=$(alsa_endpoint) && key=$(alsa_endpoint_key "$snapshot") &&
        alsa_private_file "$ALSA_SESSION/target" && [ "$(cat "$ALSA_SESSION/target")" = "$key" ] ||
        die "Connect the verified USB device before granting startup consent."
    startup_card=${key% *} startup_usb=${key#* }
    if ! alsa_startup_write "$(sound_get)" || ! alsa_app_phase ready; then
        die "Could not save ALSA startup consent."
    fi
    say "ALSA startup consent saved."
}

alsa_app_resume() {
    if ! alsa_startup_read || ! alsa_startup_bundle "$HERE" || ! alsa_app_shared_files || ! alsa_shared_compatible ||
        [ "$(cat "$ADDED" 2>/dev/null)" != 1 ] || alsa_update_busy; then
        die "ALSA startup ownership or consent could not be verified."
    fi
    if [ "$app_owner" != ssh ]; then
        if [ ! -f "$APPS/$app_owner/appinfo.json" ] || ! alsa_startup_bundle "$APPS/$app_owner/assets"; then
            die "The app that enabled ALSA compatibility is unavailable."
        fi
    fi
    if ! alsa_idle_native startup || [ -e "$ALSA_SESSION" ] || [ -L "$ALSA_SESSION" ]; then
        die "ALSA startup requires an inactive native switch and clean runtime."
    fi
    if [ -e "$alsa_link" ] || [ -L "$alsa_link" ]; then
        die "The ALSA config is no longer ours.  Leave it in place for review."
    fi
    if [ "$boot" != "$app_boot" ]; then
        app_boot=$boot
        alsa_app_phase prepared || return 1
    fi
    if ! alsa_wait 12 alsa_pick_endpoint; then
        [ -r "$ASOUND/cards" ] || die "Could not establish the USB playback capabilities."
        [ -z "$(usb_playback_entries)" ] || die "Connect exactly one USB playback endpoint for ALSA compatibility."
        alsa_handback || die "Could not verify stock Sound Out after restoration."
        alsa_app_phase waiting || return 1
        say "ALSA compatibility is waiting for the approved USB device."
        return 0
    fi
    if [ "$(alsa_endpoint_key "$alsa_target")" != "$startup_card $startup_usb" ]; then
        die "The connected USB device does not match startup consent."
    fi
    case "$alsa_target" in native*) die "This device already supports Native LG without an audio restart." ;; esac
    alsa_check_start startup
    if [ "$alsa_checked_key" != "$startup_card $startup_usb" ]; then
        die "The startup USB endpoint changed."
    fi
    if [ "$app_phase" = waiting ]; then alsa_app_phase prepared || return 1; fi
    alsa_app_arm startup
}

alsa_status_invocation() (
    identity=$(alsa_service_identity "$1") || return 1
    printf '%s\n' "${identity#* }"
)

alsa_app_status() {
    if ! alsa_recovery_pending; then say disabled; return; fi
    if ! alsa_app_read; then say "recovery-needed Invalid ownership record."; return; fi
    if [ "$(alsa_boot_generation 2>/dev/null)" != "$app_boot" ]; then say "recovery-needed Boot changed or could not be verified."; return; fi
    if [ "$app_phase" = waiting ] && alsa_startup_read && alsa_app_hook_owned &&
        [ ! -e "$alsa_link" ] && [ ! -L "$alsa_link" ] &&
        [ ! -e "$ALSA_SESSION" ] && [ ! -L "$ALSA_SESSION" ]; then say waiting; return; fi
    if { [ "$app_phase" != native ] && [ "$app_phase" != ready ]; } || ! alsa_runtime_ok || ! alsa_app_files ||
        ! alsa_owned_link "$alsa_override" ||
        [ ! -f "$alsa_override" ] || [ ! -f "$ALSA_SESSION/armed" ] || [ "$(owners)" != "$app_owner" ] ||
        ! read -r card expected_output expected_pair format extra < "$ALSA_SESSION/armed" ||
        [ "$format" != auto ] || [ -n "$extra" ] || ! alsa_valid_invocation "$expected_pair" ||
        ! gate=$(sh "$alsa_compat" authorize "$expected_output" "$card" 2>/dev/null) ||
        [ "$(cat "$ALSA_SESSION/gate.conf" 2>/dev/null)" != "$gate" ]; then
        say "recovery-needed Activation or restoration is incomplete."
        return
    fi
    if ! output=$(alsa_status_invocation "$alsa_unit") || ! pair=$(alsa_status_invocation audiod.service); then
        say "recovery-needed Could not verify both audio services."
    elif [ "$output" != "$expected_output" ]; then say "stale audiooutputd invocation changed."
    elif [ "$pair" != "$expected_pair" ]; then say "stale audiod invocation changed."
    else say armed
    fi
}

# Restore from owned state even after the endpoint or stock fingerprints change.
# See docs/development/findings.md#boot-ownership-and-recovery.
alsa_app_off() {
    alsa_app_read || die "Invalid ALSA ownership record.  Leave it in place for review."
    restart=''
    boot=$(alsa_boot_generation) || die "Could not establish whether the TV rebooted."
    if [ "$boot" != "$app_boot" ]; then
        alsa_expired_session || die "The previous ALSA session still has live state."
    else
        case "$app_phase" in
            activating|restoring) restart=uncertain ;;
            loaded|native|ready) restart=needed ;;
            prepared) if [ -L "$alsa_link" ]; then restart=needed; fi ;;
        esac
    fi
    live_session=''
    if [ -e "$ALSA_SESSION" ] || [ -L "$ALSA_SESSION" ]; then
        alsa_app_files || die "Unexpected ALSA runtime files.  Leave them in place for review."
        alsa_disarm_session || die "Could not disarm ALSA compatibility."
        live_session=1
    fi
    if [ -e "$alsa_link" ] || [ -L "$alsa_link" ]; then
        alsa_owned_link "$alsa_override" ||
            die "The ALSA config is no longer ours.  Leave it in place for review."
        if [ "$app_phase:$restart" = prepared:needed ]; then
            alsa_app_phase loaded || die "Could not record the pending ALSA cache cleanup."
        fi
        rm "$alsa_link" || die "Could not remove the owned ALSA link."
    fi
    alsa_app_shared_files || die "Unrecognized shared USB Audio files.  Leave them in place for review."
    other_owners=$(owners | awk -v owner="$app_owner" '$0 != owner')
    profile_src="$SP_SRC-$app_nonce"
    restore_profile=''
    if [ -n "$other_owners" ]; then
        awk -v s="$profile_src" '$1 == s {found=1} END {exit found}' "$MOUNTS" ||
            die "Another USB Audio owner is present and profile mount cleanup could not be verified."
    else
        layout=$(sp_mount_layout "$profile_src") || die "Unexpected systemprofile mounts.  Leave them in place for review."
        if [ -f "$ADDED" ] || [ "$layout" != clear ] || [ "$app_phase" = native ] || [ "$app_phase" = ready ]; then
            restore_profile=1
            [ "$MODE" = profile ] || die "Could not verify the native USB switch for restoration."
            watch_stop
            if ! alsa_handback || ! sp_off "$profile_src"; then die "Native USB restoration is incomplete."; fi
        fi
    fi
    case "$restart" in
        uncertain) die "An audio restart was interrupted or uncertain.  No retry was sent.  See the recovery notes." ;;
        needed)
            alsa_service_ready || die "The audio services did not become ready before the restart deadline."
            alsa_quiet || die "Could not establish audio service restart readiness."
            [ ! -e "$alsa_link" ] && [ ! -L "$alsa_link" ] ||
                die "The ALSA config is no longer ours.  Leave it in place for review."
            alsa_before_restart || die "The stock audio service or restart scope could not be verified."
            alsa_app_phase restoring || die "Could not save restoration restart intent."
            if ! alsa_restart_pair "$alsa_old" >/dev/null; then
                die "The restoration restart was not verified.  No retry will be sent."
            fi
            alsa_app_phase restored || die "Could not save the verified restoration restart."
            ;;
    esac
    if [ -n "$restore_profile" ] && [ "$restart" = needed ]; then
        alsa_handback after-restart || die "Could not verify stock Sound Out after restoration."
    fi
    if [ -z "$other_owners" ]; then
        if [ "$(sp_mount_layout "$profile_src")" != clear ] || ! sp_live || [ -n "$LIVE" ]; then
            die "The stock disabled USB flag and absence of profile mounts could not be verified."
        fi
    fi
    if [ -n "$live_session" ]; then
        if ! rm -f "$alsa_override" "$ALSA_SESSION/gate.conf" "$ALSA_SESSION/armed" "$ALSA_SESSION/armed.new" "$ALSA_SESSION/target" ||
            ! rmdir "$ALSA_SESSION"; then
            die "Could not finish removing owned ALSA runtime files."
        fi
    fi
    owner_del "$app_owner" || die "Could not release the ALSA compatibility owner."
    if [ -z "$other_owners" ]; then rm -f "$ADDED" || die "Could not clear native USB ownership."; fi
    if alsa_app_hook_owned; then
        hook_remove || die "Could not clear the owned ALSA startup hook."
    fi
    rm -f "$ALSA_STORE/startup" "$ALSA_STORE/startup.new" || die "Could not clear ALSA recovery state."
    if ! sync || ! rm "$ALSA_RECORD"; then die "Could not clear ALSA recovery state."; fi
    rm -f "$ALSA_STORE/usb-audio.sh" "$ALSA_STORE/ua.js" "$ALSA_STORE/boot.log" \
        "$ALSA_STORE/alsa/session.sh" "$ALSA_STORE/alsa/compat.sh"
    rmdir "$ALSA_STORE/alsa" "$ALSA_STORE" 2>/dev/null || :
    say "Native USB with ALSA compatibility is off."
}

cmd_alsa_app() (
    is_root || die "ALSA compatibility needs root."
    umask 077
    if alsa_legacy_present; then die "Restore the legacy experimental session first."; fi
    case "$1" in
        on)
            app_owner=$(default_owner)
            if alsa_update_busy; then die "Wait for the app update to finish."; fi
            alsa_app_select ;;
        off|reconcile|startup|resume)
            alsa_lock
            alsa_bound_luna
            alsa_recovery_pending || die "There is no app-owned ALSA compatibility state."
            if [ "$1" = startup ]; then alsa_app_startup_consent; return $?; fi
            if [ "$1" != off ]; then
                alsa_app_read || die "Invalid ALSA ownership record."
                boot=$(alsa_boot_generation) || return 1
                if [ "$1" = resume ]; then
                    [ "$boot" = "$app_boot" ] && [ "$app_phase" = waiting ] ||
                        die "ALSA compatibility is not waiting for the USB device."
                    alsa_app_resume
                    return $?
                fi
                if [ "$boot" = "$app_boot" ]; then
                    if [ "$app_phase" = waiting ]; then say "ALSA compatibility is waiting for the approved USB device."
                    else say "ALSA compatibility needs explicit Off on this boot."; fi
                    return 0
                fi
                alsa_wait "${2:-0}" sp_live || die "systemprofile did not answer.  Run explicit Off after startup."
                case "$app_phase" in
                    ready|waiting)
                        alsa_expired_session || die "The previous ALSA session still has live state."
                        if ! alsa_update_busy && app_gone "$app_owner"; then
                            alsa_app_off
                            return $?
                        fi
                        alsa_app_shared_files && [ "$(owners)" = "$app_owner" ] ||
                            die "ALSA startup ownership or consent could not be verified."
                        if [ -L "$alsa_link" ]; then rm "$alsa_link" || return 1; fi
                        alsa_app_resume
                        return $?
                        ;;
                esac
            fi
            alsa_app_off
            ;;
    esac
)

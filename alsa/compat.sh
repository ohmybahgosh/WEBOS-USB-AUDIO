#!/bin/sh
# Native USB ALSA configuration and one-shot playback probe.
set -eu
export LC_ALL=C

ROOT=${UA_ROOT:-}
ASOUND=$ROOT/proc/asound
SYS=$ROOT/sys
STOCK=$ROOT/usr/share/alsa/alsa.conf

fail() { printf '%s\n' "$*" >&2; exit 1; }

card_name() {
    case "$1" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac
    case "$1" in *[A-Za-z_]*) [ "${#1}" -le 15 ] ;; *) return 1 ;; esac
}

card_index() {
    case "$1" in [0-9]|[1-9][0-9]) return 0 ;; *) return 1 ;; esac
}

invocation() {
    case "$1" in *[!0-9a-f]*|00000000000000000000000000000000) return 1 ;; esac
    [ "${#1}" -eq 32 ]
}

config_path() {
    case "$1" in /*) ;; *) return 1 ;; esac
    case "$1" in *[!A-Za-z0-9_./-]*) return 1 ;; esac
}

# Stable dispatch for device 0. Only the authorized invocation evaluates
# the live card, even if ALSA has cached this configuration across a replug.
override() {
    if ! card_name "$1" || ! config_path "$2"; then
        fail "Invalid card or authorization path."
    fi
    printf 'ua_alsa.candidate."%s".d0 "ua_alsa.lookup"\n' "$1"
    awk 'BEGIN {for (i=0; i<100; i++) printf "ua_alsa.candidate.\"%d\".d0 \"ua_alsa.lookup\"\n", i}'
    cat <<CONFIG
ua_alsa.lookup {
    @args [ CARD SUBDEV ]
    @args.CARD { type string }
    @args.SUBDEV { type integer }
    @func refer
    file "$2"
    name {
        @func concat
        strings [
            "ua_alsa_gate.i"
            { @func getenv vars [ INVOCATION_ID ] default "none" }
            ":CARD=" \$CARD ",SUBDEV=" \$SUBDEV
        ]
    }
    default {
        type hw
        card \$CARD
        device 0
        subdevice \$SUBDEV
        hint {
            show { @func refer name defaults.namehint.extended }
            description "Direct hardware device without any conversions"
        }
    }
}
CONFIG
    cat <<'CONFIG'
pcm.!hw {
    @args [ CARD DEV SUBDEV ]
    @args.CARD {
        type string
        default {
            @func getenv
            vars [ ALSA_PCM_CARD ALSA_CARD ]
            default { @func refer name defaults.pcm.card }
        }
    }
    @args.DEV {
        type integer
        default {
            @func igetenv
            vars [ ALSA_PCM_DEVICE ]
            default { @func refer name defaults.pcm.device }
        }
    }
    @args.SUBDEV {
        type integer
        default { @func refer name defaults.pcm.subdevice }
    }
    @func refer
    name {
        @func concat
        strings [
            "ua_alsa.candidate." $CARD ".d" $DEV
            ":CARD=" $CARD ",SUBDEV=" $SUBDEV
        ]
    }
    default {
        type hw
        card $CARD
        device $DEV
        subdevice $SUBDEV
        hint {
            show { @func refer name defaults.namehint.extended }
            description "Direct hardware device without any conversions"
        }
    }
}
CONFIG
}

# Authorize at open: LG can open raw playback before a reconnect watcher
# reacts. See docs/development/findings.md#playback-and-configuration.
# Failed lookups fall back to stock hw.
authorize() {
    invocation "$1" || fail "Invalid invocation ID."
    card_name "$2" || fail "Invalid authorized card."
    cat <<CONFIG
!ua_alsa_gate {
 i$1 {
    @args [ CARD SUBDEV ]
    @args.CARD { type string }
    @args.SUBDEV { type integer }
    @func refer
    name {
        @func concat
        strings [
            "ua_alsa_gate.valid." { @func card_id card \$CARD }
            "." { @func card_driver card \$CARD } ":SUBDEV=" \$SUBDEV
        ]
    }
    default { type hw card \$CARD device 0 subdevice \$SUBDEV }
 }
 valid."$2"."USB-Audio" {
    @args [ SUBDEV ]
    @args.SUBDEV { type integer }
    type asym
    playback.pcm {
        type plug
        slave {
            pcm { type hw card "$2" device 0 subdevice \$SUBDEV }
        }
    }
    capture.pcm { type hw card "$2" device 0 subdevice \$SUBDEV }
 }
}
CONFIG
}

disarm() { printf '%s\n' '!ua_alsa_gate {}'; }

# Classify the reviewed native application tuple within one playback
# alternate setting. Ignore the live-status header and capture formats.
playback_profile() {
    awk '
        function finish() {
            if (!block) return
            if (alt == 1 && fmt == 1 && ch == 1 && rates == 1 && s16 && stereo && rate48) native=1
        }
        /^Playback:$/ { playback=1; next }
        /^Capture:$/ { finish(); block=0; playback=0; next }
        playback && $1 == "Interface" && NF == 2 && $2 ~ /^[0-9]+$/ {
            finish()
            block=1; alt=fmt=ch=rates=0
            s16=stereo=rate48=0
        }
        playback && block && $1 == "Altset" && NF == 2 && $2 ~ /^[0-9]+$/ { alt++ }
        playback && block && $1 == "Format:" {
            fmt++
            for (i=2; i<=NF; i++) if ($i == "S16_LE") s16=1
        }
        playback && block && $1 == "Channels:" {
            ch++; stereo=(NF == 2 && $2 == 2)
        }
        playback && block && $1 == "Rates:" {
            rates++
            value=$0; sub(/^[ \t]*Rates:[ \t]*/, "", value); sub(/[ \t]*$/, "", value)
            if (value ~ /^[1-9][0-9]* - [1-9][0-9]* \(continuous\)$/) {
                rate48=($2 <= 48000 && $4 >= 48000)
            } else if (value ~ /^[1-9][0-9]*(,[ \t]*[1-9][0-9]*)*$/) {
                rate48=(value ~ /(^|,[ \t]*)48000(,|$)/)
            }
        }
        END {
            finish()
            print native ? "native" : "convert"
        }' "$1"
}

endpoint() (
    card_name "$1" && card_index "$2" || return 1
    card=$ASOUND/card$2
    [ "$(cat "$card/id")" = "$1" ] && [ -d "$card/pcm0p/sub0" ] || return 1
    set -- "$card"/pcm*p
    [ "$#" -eq 1 ] && [ "$1" = "$card/pcm0p" ] || return 1
    link=$SYS/class/sound/${card##*/}/device
    path=$(readlink -f "$link") || return 1
    case "$path" in "$SYS"/devices/*) ;; *) return 1 ;; esac
    [ "$path/subsystem" -ef "$SYS/bus/usb" ] &&
        grep -Fxq DEVTYPE=usb_interface "$path/uevent" || return 1
    if ! playback_profile "$card/stream0" 2>/dev/null; then printf 'convert\n'; fi
    # Snapshot the connection only for the initial probe and activation.
    stat -c '%d:%i' "$card" "$path" || return 1
    cat "$path/../busnum" "$path/../devnum" || return 1
    printf '%s\n' "$path"
)

# Run one fresh ALSA process. The config directory is private and temporary.
# A successful probe gives no permission to change the service or its config.
probe() (
    card=$1 index=$2
    if ! card_name "$1" || ! card_index "$2"; then fail "Invalid card or index."; fi
    if ! config_path "$STOCK" || [ ! -r "$STOCK" ]; then fail "Stock ALSA config is unavailable."; fi
    before=$(endpoint "$card" "$index") || fail "USB playback endpoint does not match the trial layout."
    case "$before" in convert*) ;; *) fail "This endpoint already supports the native playback parameters." ;; esac
    id=$(tr -d '-' < "$ROOT/proc/sys/kernel/random/uuid")
    invocation "$id" || fail "Could not get a fresh invocation ID."
    umask 077
    dir=$(mktemp -d /tmp/ua-alsa-probe.XXXXXXXX) || exit 1
    trap 'rm -f "$dir/probe.conf" "$dir/auth.conf" "$dir/setup"; rmdir "$dir"' EXIT
    trap 'exit 1' HUP INT TERM
    {
        printf '<%s>\n' "$STOCK"
        override "$1" "$dir/auth.conf"
    } > "$dir/probe.conf"
    authorize "$id" "$1" > "$dir/auth.conf"
    [ "$(endpoint "$card" "$index")" = "$before" ] || fail "USB endpoint changed before playback."
    pcm="hw:$1,0"
    shift 2
    status=0
    LD_LIBRARY_PATH='' LD_PRELOAD='' LD_AUDIT='' \
        timeout 5 env -i LC_ALL=C HOME="$dir" XDG_CONFIG_HOME="$dir" \
            ALSA_CONFIG_DIR="${STOCK%/*}" ALSA_CONFIG_PATH="$dir/probe.conf" INVOCATION_ID="$id" \
            "$@" -D "$pcm" -M -v -t raw -f S16_LE -c 2 -r 48000 -d 1 /dev/zero 2>"$dir/setup" || status=$?
    cat "$dir/setup" >&2
    [ "$(endpoint "$card" "$index")" = "$before" ] || fail "USB endpoint changed during playback."
    if [ "$status" = 0 ]; then
        awk '
            /^Plug PCM:/ { plug=1 }
            plug && $1 == "access" && !access { access=$3 }
            plug && $1 == "format" && !format { format=$3 }
            plug && $1 == "channels" && !channels { channels=$3 }
            plug && $1 == "rate" && !rate { rate=$3 }
            END { exit !(plug && access == "MMAP_INTERLEAVED" && format == "S16_LE" && channels == 2 && rate == 48000) }
        ' "$dir/setup" || fail "The generated plug did not verify the native application parameters."
    fi
    exit "$status"
)

case "$#:${1:-}" in
    3:config) override "$2" "$3" ;;
    3:authorize) authorize "$2" "$3" ;;
    1:disarm) disarm ;;
    3:endpoint) endpoint "$2" "$3" ;;
    3:probe)
        player=$(command -v aplay) || fail "No ALSA player found."
        config_path "$player" || fail "The ALSA player needs an absolute path."
        probe "$2" "$3" "$player"
        ;;
    *) fail "Usage: compat.sh config CARD AUTH_FILE | authorize INVOCATION_ID CARD | disarm | probe CARD INDEX" ;;
esac

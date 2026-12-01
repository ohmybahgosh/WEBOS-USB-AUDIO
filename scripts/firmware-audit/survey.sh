#!/bin/bash
# Survey one LG TV firmware file for LG's hidden USB sound output, then
# clean up.
#
# Usage: scripts/firmware-audit/survey.sh FIRMWARE.zip|FIRMWARE.epk [LABEL]
#
# Unpacks the firmware with epk2extract (https://github.com/openlgtv/epk2extract,
# set EPK2EXTRACT to its build_linux/epk2extract) and prints one
# tab-separated line:
#
#   label  firmware  release  kernel  speaker  audiod  usbaudio  products  tooltypes
#
#   release    the first line of etc/starfish-release (webOS's own version)
#   kernel     the kernel version, from the root filesystem's modules folder
#   speaker    audiod's sound output config defines usb_speaker
#   audiod     where the audiod binary reads the gate: configd (usbSoundOutput
#              in profile.list, webOS 22 to 25), systemprofile
#              (audioRenderer's enableUsbSoundOutput, webOS 26), or no.  The
#              name alone isn't enough: webOS 26's audiod still has
#              "usbSoundOutput" in a log message but reads systemprofile
#   usbaudio   snd-usb-audio: builtin, module or no (from modules.builtin, the
#              modules folder, or the kernel's own config when KERNEL_INFO
#              points at LG-USB-2-ETH0's scripts/firmware-audit/kernel-info.py)
#   products   configd product layers whose profile.list has usbSoundOutput,
#              or on webOS 26, systemprofile device layers with
#              enableUsbSoundOutput true
#   tooltypes  the toolTypes check_product.sh maps to those layers
#
# webOS 26 firmware has no rootfs.pak: its root filesystem is one of the
# squashfs images inside super.pak, the one with etc/configd.
#
# Everything it unpacked is deleted afterwards.  Needs python3, unzip and
# unsquashfs (squashfs-tools).  Read only: it never touches a TV.
set -u

FW=$1
LABEL=${2:-$(basename "$FW")}
EPK2EXTRACT=${EPK2EXTRACT:?set EPK2EXTRACT to epk2extract/build_linux/epk2extract}
KERNEL_INFO=${KERNEL_INFO:-}

W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT

case "$FW" in
    *.zip) unzip -q -o "$FW" -d "$W/zip"; EPK=$(find "$W/zip" -name '*.epk' | head -n 1) ;;
    *) EPK=$FW ;;
esac
[ -n "$EPK" ] || { printf '%s\tno epk\n' "$LABEL"; exit 0; }
ln -s "$(cd "$(dirname "$EPK")" && pwd)/$(basename "$EPK")" "$W/fw.epk"
( cd "$(dirname "$EPK2EXTRACT")" && "$EPK2EXTRACT" "$W/fw.epk" > "$W/extract.log" 2>&1 ) || true

ROOTFS=$(find "$W" -name rootfs.pak | head -n 1)
OFF=""
if [ -z "$ROOTFS" ]; then
    SUPER=$(find "$W" -name super.pak | head -n 1)
    if [ -n "$SUPER" ]; then
        for o in $(python3 -c "
import sys
f = open(sys.argv[1], 'rb'); off = 0; B = 64 << 20
while True:
    f.seek(off); d = f.read(B)
    if not d: break
    i = d.find(b'hsqs')
    while i != -1:
        if (off + i) % 4096 == 0: print(off + i)
        i = d.find(b'hsqs', i + 1)
    off += B" "$SUPER"); do
            if unsquashfs -o "$o" -l "$SUPER" 2>/dev/null | grep -q 'squashfs-root/etc/configd$'; then
                ROOTFS=$SUPER; OFF=$o; break
            fi
        done
    fi
fi
ver=$(basename "$EPK" | sed -n 's/.*-\([0-9]\{2\}\.[0-9]\{2\}\.[0-9]\{2\}\)_.*/\1/p')
[ -n "$ROOTFS" ] || { printf '%s\t%s\tno root filesystem\n' "$LABEL" "$ver"; exit 0; }

R="$W/rfs"
unsquashfs -q -n ${OFF:+-o $OFF} -d "$R" "$ROOTFS" etc/configd etc/palm/audiod etc/starfish-release \
    usr/sbin/audiod lib/modules usr/lib/modules boot > /dev/null 2>&1 || true

release=$(head -n 1 "$R/etc/starfish-release" 2>/dev/null)
kernel=""
for k in "$R"/lib/modules/[0-9]* "$R"/usr/lib/modules/[0-9]*; do
    if [ -d "$k" ]; then kernel=$(basename "$k"); break; fi
done
if grep -rq usb_speaker "$R/etc/palm/audiod" 2>/dev/null; then speaker=yes; else speaker=no; fi
if strings "$R/usr/sbin/audiod" 2>/dev/null | grep -q enableUsbSoundOutput; then audiod=systemprofile
elif strings "$R/usr/sbin/audiod" 2>/dev/null | grep -qx usbSoundOutput; then audiod=configd
else audiod=no; fi

usb="?"
b=$(find "$R" -name modules.builtin 2>/dev/null | head -n 1)
if [ -n "$b" ]; then
    if grep -q 'snd-usb-audio' "$b"; then usb=builtin; else usb=no; fi
    if find "$(dirname "$b")" -name 'snd-usb-audio.ko*' 2>/dev/null | grep -q .; then usb=module; fi
fi
if [ "$usb" = "?" ] && [ -n "$KERNEL_INFO" ]; then
    img=$(find "$R/boot" "$W" -maxdepth 3 -type f \( -name 'Image*' -o -name 'kernel.pak' \) 2>/dev/null | head -n 1)
    if [ -n "$img" ]; then
        mkdir -p "$W/save"
        python3 "$KERNEL_INFO" "$img" "$W/save" > /dev/null 2>&1
        if [ -f "$W/save/config" ]; then
            if grep -q '^CONFIG_SND_USB_AUDIO=y' "$W/save/config"; then usb=builtin
            elif grep -q '^CONFIG_SND_USB_AUDIO=m' "$W/save/config"; then usb=module
            else usb=no; fi
        fi
    fi
fi

prods=$(grep -rl usbSoundOutput "$R/etc/configd/layers/product" 2>/dev/null | sed 's#.*/product/##; s#/profile.json##' | tr '\n' ' ')
if [ "$audiod" = systemprofile ]; then
    prods=$(grep -rl '"enableUsbSoundOutput": *true' "$R/etc/webos-profile/platform/layers" 2>/dev/null | sed 's#/profile.json##; s#.*/##' | tr '\n' ' ')
fi
tools=""
for p in $prods; do
    t=$(grep -B3 "echo \"$p\"" "$R/etc/configd/scripts/check_product.sh" 2>/dev/null | grep -o 'toolType == "[A-Z0-9]*"' | sed 's/.*"\(.*\)"/\1/' | tr '\n' ' ')
    tools="$tools$p:${t:-?} "
done

printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$LABEL" "$ver" "$release" "$kernel" "$speaker" "$audiod" "$usb" "${prods:-none}" "${tools:-none}"

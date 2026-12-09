#!/bin/sh
# Build the copier.
#
#   sh copier/build.sh            copier/bin/uacopy-armv7 (the TV's, static)
#   sh copier/build.sh native     copier/bin/uacopy (this computer's, for
#                                 copier/measure.py)
#
# The TV's is 32-bit ARM (armv7, hard float), which every webOS TV runs, even
# on a 64-bit kernel, and static, so it needs nothing on the TV.  It needs
# arm-linux-gnueabihf-gcc (Debian and Ubuntu: gcc-arm-linux-gnueabihf).
# The same compiler version gives the same file, byte for byte: CI checks the
# committed copier/bin/uacopy-armv7 against its source that way.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
SRC="uacopy.c tinyalsa/src/pcm.c tinyalsa/src/pcm_hw.c tinyalsa/src/limits.c tinyalsa/src/compat.c"
FLAGS="-O2 -std=gnu11 -Wall -Itinyalsa/include -ffile-prefix-map=$HERE=. -fno-ident"
cd "$HERE"
mkdir -p bin
if [ "${1:-}" = native ]; then
    # shellcheck disable=SC2086
    ${CC:-cc} $FLAGS -o bin/uacopy $SRC -lm
    echo "Built copier/bin/uacopy"
    exit 0
fi
CC=${CC:-arm-linux-gnueabihf-gcc}
command -v "$CC" > /dev/null || { echo "Needs $CC (gcc-arm-linux-gnueabihf)" >&2; exit 1; }
# shellcheck disable=SC2086
"$CC" $FLAGS -march=armv7-a -mfpu=vfpv3-d16 -mfloat-abi=hard -static -Wl,--build-id=none -s -o bin/uacopy-armv7 $SRC -lm
echo "Built copier/bin/uacopy-armv7 ($("$CC" -dumpversion), sha256 $(sha256sum bin/uacopy-armv7 | cut -d ' ' -f 1))"

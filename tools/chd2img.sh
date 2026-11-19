#!/bin/sh
# Expands a CHD (MAME's compressed disk image) into a raw image. The MiSTer
# side reads a raw image directly, so this is the form it needs.
#
#   ./tools/chd2img.sh 853jaa11.chd disk/bm2ndmix.img
#
# chdman comes with Homebrew's rom-tools: brew install rom-tools
set -e
[ $# -eq 2 ] || { echo "usage: $0 <in.chd> <out.img>" >&2; exit 1; }
chdman extractraw -i "$1" -o "$2" -f

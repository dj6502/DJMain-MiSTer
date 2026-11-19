#!/bin/sh
# Imports the TG68 sources and applies the DJMain changes.
#
# The sources themselves live in third_party/TG68K.C (a submodule) and are not
# duplicated here. Referring to them in place would be nicer, but Quartus needs
# fixed file names, so they are copied into cpu/ and patched there; the copies
# are listed in .gitignore.
#
# Upstream uses CRLF line endings, which are normalised to LF while copying.
set -e
D="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$D/third_party/TG68K.C"

if [ ! -f "$SRC/TG68K_Pack.vhd" ]; then
  echo "third_party/TG68K.C is empty; run git submodule update --init first" >&2
  exit 1
fi

for f in TG68K.vhd TG68K_ALU.vhd TG68K_Pack.vhd TG68KdotC_Kernel.vhd; do
  tr -d '\r' < "$SRC/$f" > "$D/cpu/$f"
done

patch -p1 -d "$D/cpu" -i "$D/cpu/djmain.patch" --posix
echo "TG68 imported"

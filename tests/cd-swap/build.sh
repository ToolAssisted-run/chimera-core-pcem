#!/bin/sh
# build.sh <out dir>: the CD Swap test's files. cdswap.img, a 360 KB floppy
# that boots the test program (cdswap.asm, assembled with nasm), and two
# small CDs made by make-iso.py, discA.iso and discB.iso, whose MARKER.TXT
# starts with "A" and "B". The same files every time.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$1"
out="$(cd "$1" && pwd)"
command -v nasm >/dev/null 2>&1 || { echo "no nasm: install nasm"; exit 1; }
nasm -f bin -o "$out/cdswap.bin" "$here/cdswap.asm"
python3 - "$out/cdswap.bin" "$out/cdswap.img" <<'PY'
import sys
boot = open(sys.argv[1], "rb").read()
if len(boot) != 4608 or boot[510:512] != b"\x55\xaa":
    sys.exit("not the test program (a boot sector, a sector, 7 sectors): %s" % sys.argv[1])
open(sys.argv[2], "wb").write(boot + bytes(368640 - len(boot)))
PY
python3 "$here/make-iso.py" "$out/discA.iso" CDSWAP_A "A: test disc A"
python3 "$here/make-iso.py" "$out/discB.iso" CDSWAP_B "B: test disc B"
echo "cdswap.img: sha1 $(sha1sum "$out/cdswap.img" | cut -c1-40)"

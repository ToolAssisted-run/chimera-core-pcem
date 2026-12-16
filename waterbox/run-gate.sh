#!/bin/sh
# The PCem core's gate.
#
# Written against ~/chimera/docs/gates.md, and specifically against the three
# ways this project has already watched a gate go green on a broken thing:
#
#   * a DEAD machine reports an enormous speed and finishes instantly, so
#     every leg asserts liveness FIRST (docs/M1B.md section 6b);
#   * an END-STATE digest did not notice the emulated CPU being halved, so the
#     comparison is a per-frame digest STREAM;
#   * a guest build that failed under dash was silently packaged as the
#     PREVIOUS binary, so the package leg checks the core.wbx is newer than
#     the sources it was built from.
#
# Every leg here has been run in its broken form and seen to go red; where a
# leg has a negative control it is run as part of the gate rather than
# described.
#
# Usage: ./run-gate.sh [-r <chimera root>] [-m <minibox dir>]
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
chimera_root="${CHIMERA_ROOT:-$HOME/chimera}"
mb="${MINIBOX_DIR:-$chimera_root/extern/chimera-common-minibox}"
roms="${PCEM_ROMS:-$HOME/PCem-ROMs}"
while getopts "r:m:" opt; do
	case "$opt" in
		r) chimera_root="$OPTARG" ;;
		m) mb="$OPTARG" ;;
		*) exit 2 ;;
	esac
done

work="$root/build/gate"
rm -rf "$work"; mkdir -p "$work"
run="$chimera_root/build/meson-linux/chimera-run"
pkg="$chimera_root/build/Cores/pcem.chimeraCore"

pass=0; fail=0; skip=0
report() {
	case "$1" in
		PASS) pass=$((pass+1)) ;;
		FAIL) fail=$((fail+1)) ;;
		SKIP) skip=$((skip+1)) ;;
	esac
	printf '%-6s %-34s %s\n' "$1" "$2" "${3:-}"
}

finish() {
	printf '\n%d passed, %d failed, %d skipped\n' "$pass" "$fail" "$skip"
	# A gate that skipped everything has proven nothing, and must not read as a
	# pass (gates.md).
	[ "$pass" -eq 0 ] && { echo "NOTHING RAN"; exit 1; }
	[ "$fail" -eq 0 ] || exit 1
	exit 0
}

# A SKIP is visible here and in the summary, and a gate that skipped
# everything is NOT a pass - see finish().
[ -x "$run" ]  || { report SKIP "everything" "no chimera-run at $run"; }

# ---------------------------------------------------------------- 1. build
if sh "$here/build-package.sh" -r "$chimera_root" -m "$mb" > "$work/package.log" 2>&1; then
	report PASS "package builds"
else
	report FAIL "package builds" "see build/gate/package.log"
fi

if MINIBOX_DIR="$mb" sh "$here/build-run-wbx.sh" > "$work/run-wbx.log" 2>&1; then
	report PASS "the harness builds"
else
	report FAIL "the harness builds" "see build/gate/run-wbx.log"
fi

# The core.wbx inside the package must be NEWER than the driver it is built
# from. This is the leg that would have caught the stale-binary package.
if [ -f "$root/build/wbx/pcem.wbx" ] \
   && [ "$root/build/wbx/pcem.wbx" -nt "$here/pcem-driver.c" ]; then
	report PASS "core.wbx is not stale"
else
	report FAIL "core.wbx is not stale" "older than pcem-driver.c"
fi

# ------------------------------------------- 1b. the declaration is legal
# A slot id of "floppyA" shipped and nothing caught it - not the package
# build, not this gate, not loading the core. Only a user creating a project
# ever saw it, and the complaint named THEIR file. Never again.
if python3 "$root/tools/check-declaration.py" "$here/waterbox.config" \
   "$here/file_slots.json" > "$work/decl.log" 2>&1; then
	report PASS "the declaration is legal" "$(tail -1 "$work/decl.log")"
else
	report FAIL "the declaration is legal" "$(grep -m1 BAD "$work/decl.log")"
fi

# ------------------------------------------------- 1c. the presets are legal
# A preset is a bundle of setting values the wizard writes INTO the settings
# and is then finished with, and a key the core misdeclared is IGNORED and only
# named on a status line nobody reads. So it is checked here instead.
if python3 "$root/tools/check-presets.py" "$here/waterbox.config" "$here/languages/en.json" \
   > "$work/presets.log" 2>&1; then
	report PASS "the presets are legal" "$(tail -1 "$work/presets.log")"
else
	report FAIL "the presets are legal" "$(grep -m1 BAD "$work/presets.log")"
fi

# NEGATIVE CONTROL, run every time rather than described. Three breaks, one per
# rule that has ever been got wrong here:
#
#   * a preset that names a setting this core does not have - the frontend
#     drops it and only whispers on a status line;
#   * a preset that puts a string where the core declared an int;
#   * a preset that does not name its BOARD. That is the most important thing a
#     preset says, and the first version of this work left it out of all five
#     on a misreading of ApplySelectedPreset - so this is the rule most in need
#     of a control, not least.
python3 - "$here/waterbox.config" "$work/presets-broken.config" <<'PRESETBREAK'
import json, sys
cfg = json.loads(open(sys.argv[1]).read())
cfg["presets"][0]["values"]["thereIsNoSuchSetting"] = 1
cfg["presets"][1]["values"]["memSizeKB"] = "eight megabytes"
cfg["presets"][2]["values"].pop("machine", None)
open(sys.argv[2], "w").write(json.dumps(cfg))
PRESETBREAK
if python3 "$root/tools/check-presets.py" "$work/presets-broken.config" "$here/languages/en.json" \
   > "$work/presets-neg.log" 2>&1; then
	report FAIL "a misdeclared preset is caught" "it passed - the leg is blind"
else
	report PASS "a misdeclared preset is caught" \
		"negative control, $(grep -c BAD "$work/presets-neg.log") caught"
fi

# ------------------------------------------ 1b. a free PC, built from source
# PCem's ROM set is not ours to put on a public CI runner, so on one the legs
# below have no machine. Sergey Kiselev's 8088 BIOS is free (GPL-3.0) and
# PCem's Xi 8088 machine is made for it: built from source here, with a CGA
# that shows text in a stand-in for IBM's character ROM made from the BIOS's
# own font, it is a PC that boots to its BIOS screen with nothing of anybody's
# in it (chimera issue 260). For these checks only; tests/free-bios/ says how.
#   PCEM_FREE_BIOS_SRC   a checkout of the source tests/free-bios/8088_bios.ref
#                        names (and nasm and cmake to build it)
fb="${PCEM_FREE_BIOS_SRC:-}"
if [ -z "$fb" ]; then
	report SKIP "free PC: every leg (five)" "needs PCEM_FREE_BIOS_SRC (a checkout of tests/free-bios/8088_bios.ref), nasm and cmake"
elif ! sh "$root/tests/free-bios/build.sh" "$fb" "$work/free-bios" > "$work/free-bios.log" 2>&1; then
	report FAIL "free PC: the BIOS builds" "$(tail -3 "$work/free-bios.log" | tr '\n' ' ')"
else
	echo "# $(tail -1 "$work/free-bios.log")"
	xw="$work/xi8088"; mkdir -p "$xw"
	cp "$work/free-bios/xi8088_bios-xi8088.bin" "$work/free-bios/mda.rom" "$xw/"
	xiset='{"system":"x86 PC","machine":"xi8088 - [8088] Xi8088","cpu":"8088/4.77","fpu":"none","memSizeKB":640,"videoCard":"cga - CGA","soundCard":"none - None","hddController":"none - None","fpsNumerator":100,"fpsDenominator":1}'
	printf '%s' "$xiset" > "$xw/settings"
	xrun() { "$root/build/wbx/run-wbx" "$root/build/wbx/pcem.wbx" "$@" 2>/dev/null; }
	# the screen is drawn, and it changed: the BIOS writes its lines one by one
	xrun "$xw" 600 --shot 59="$work/xi-59.ppm" > /dev/null
	xrun "$xw" 600 --shot 599="$work/xi-599.ppm" > /dev/null
	lit=$(python3 - "$work/xi-59.ppm" "$work/xi-599.ppm" <<'PY'
import sys
def px(path):
    d = open(path, "rb").read()
    # P6 header: magic, size, maximum, then the pixels
    parts = d.split(b"\n", 3)
    return parts[3]
a, b = px(sys.argv[1]), px(sys.argv[2])
lit = sum(1 for i in range(0, len(b), 3) if b[i] | b[i + 1] | b[i + 2])
print(lit if a != b else 0)
PY
)
	if [ "${lit:-0}" -gt 1000 ]; then
		report PASS "free PC: it reaches its BIOS screen" "$lit lit pixels at frame 599, and not the picture of frame 59"
	else
		report FAIL "free PC: it reaches its BIOS screen" "${lit:-0} lit pixels (0 also when frames 59 and 599 are the same picture)"
	fi
	x1=$(xrun "$xw" 600 | sed -n 's/.*stream=\([0-9a-f]*\).*/\1/p')
	x2=$(xrun "$xw" 600 | sed -n 's/.*stream=\([0-9a-f]*\).*/\1/p')
	if [ -n "$x1" ] && [ "$x1" = "$x2" ]; then
		report PASS "free PC: deterministic over two runs" "stream=$x1"
	else
		report FAIL "free PC: deterministic over two runs" "$x1 vs $x2"
	fi
	printf '%s' "$xiset" | sed 's|"cpu":"8088/4.77"|"cpu":"8088/7.16"|' > "$xw/settings"
	x3=$(xrun "$xw" 600 | sed -n 's/.*stream=\([0-9a-f]*\).*/\1/p')
	printf '%s' "$xiset" > "$xw/settings"
	if [ -n "$x3" ] && [ "$x3" != "$x1" ]; then
		report PASS "free PC: the stream notices another CPU speed" "negative control"
	else
		report FAIL "free PC: the stream notices another CPU speed" "it did not - the legs above are blind"
	fi
	xs=$(xrun "$xw" 600 --state-roundtrip 300 | sed -n 's/^STATE //p')
	xr1=$(printf '%s' "$xs" | sed -n 's/.*replay=\([0-9a-f]*\)\/[0-9a-f]*.*/\1/p')
	xr2=$(printf '%s' "$xs" | sed -n 's/.*replay=[0-9a-f]*\/\([0-9a-f]*\).*/\1/p')
	if [ -n "$xr1" ] && [ "$xr1" = "$xr2" ]; then
		report PASS "free PC: a state taken and loaded replays the same" "state at frame 300 of 600"
	else
		report FAIL "free PC: a state taken and loaded replays the same" "${xs:-no STATE line}"
	fi
	# A Turbo seek runs frames without drawing them and stores states on the
	# way: each must be the same bytes as a state stored after the same frames
	# drawn (the drawing switch is in no state). A project of the free PC, a
	# blank floppy and 600 idle frames, whose BIOS screen fills in as it runs.
	python3 -c "open('$xw/blank.img','wb').write(bytes(1474560))"
	python3 -c "import json; n=len(json.load(open('$here/waterbox.config'))['input']['buttons']); open('$xw/movie.txt','w').write(('|' + '    0,' * 8 + '.' * n + '|\\n') * 600)"
	xfw="--firmware xi8088_bios-xi8088.bin=$xw/xi8088_bios-xi8088.bin --firmware mda.rom=$xw/mda.rom"
	# shellcheck disable=SC2086
	if "$run" --new-project "$xw/p.chimeraProject" "$pkg" "$xw/blank.img" --movie "$xw/movie.txt" --settings "$xiset" $xfw \
	   > "$work/turbo.make.log" 2>&1 \
	   && "$run" --project "$xw/p.chimeraProject" "$pkg" $xfw --check-turbo-states 300,450,600 > "$work/turbo.log" 2>&1 \
	   && [ "$(grep -c ': the same' "$work/turbo.log")" = 3 ]; then
		report PASS "free PC: Turbo stores the states play does" "frames 300, 450 and 600 drawn and not drawn: the same bytes"
	else
		report FAIL "free PC: Turbo stores the states play does" "$(grep -m1 ': differs' "$work/turbo.log" | cut -c14-) $(grep -m1 '^turbo-states   ' "$work/turbo.log" | cut -c16-) (see build/gate/turbo.log)"
	fi
fi

# Every leg from here on runs a machine, and every PC machine needs its BIOS,
# which is not ours to ship: without the ROM set (a public CI runner) the gate
# stops at what it can prove - the package builds, fresh, from a declaration
# that is legal - and says what it did not run.
if [ ! -d "$roms" ]; then
	report SKIP "every leg that runs a machine" "no PCem ROM set at $roms (PCEM_ROMS)"
	finish
fi

# ------------------------------------------------------- 2. it runs at all
settings='{"system":"x86 PC","machine":"ga686bx - [Slot 1] Gigabyte GA-686BX",
 "cpu":"Pentium II/450","fpu":"builtin","dynarec":true,"memSizeKB":262144,
 "videoCard":"v3_3000 - 3DFX Voodoo 3 3000","soundCard":"sbawe32 - Sound Blaster AWE32",
 "hddController":"ide - [IDE] Standard IDE","mouseType":"2-button mouse (PS/2)",
 "driveAType":"3.5\" 2.88M","driveBType":"5.25\" 1.2M","videoSpeed":"Fast VLB/PCI",
 "fpsNumerator":100,"fpsDenominator":1}'
frames=1500
python3 - "$work/movie.txt" "$frames" "$here/waterbox.config" <<'PY'
import json, sys
out, n = sys.argv[1], int(sys.argv[2])
buttons = len(json.load(open(sys.argv[3]))["input"]["buttons"])
# eight axes now: two relative mouse, two absolute mouse POSITION, four
# joystick. A position of zero is the left edge, and since it never changes
# and the first frame deliberately places nothing, this movie moves no mouse.
line = "|" + "    0," * 8 + "." * buttons + "|\n"
open(out, "w").write(line * n)
PY

fw="--firmware ga686bx_6BX.F2a=$roms/ga686bx/6BX.F2a \
--firmware voodoo3_3000_3k12sd.rom=$roms/voodoo3_3000/3k12sd.rom \
--firmware awe32.raw=$roms/awe32.raw --firmware mda.rom=$roms/mda.rom"

# a game runs only in a project (Chimera, 2026-10-26), and the package wants a
# disk in one: a blank floppy, which boots nothing, so the BIOS runs as with no
# medium; the movie is its input and the ROMs its firmware
python3 -c "open('$work/blank.img','wb').write(bytes(1474560))"
# shellcheck disable=SC2086
if "$run" --new-project "$work/a.chimeraProject" "$pkg" "$work/blank.img" --movie "$work/movie.txt" --settings "$settings" $fw \
   > "$work/a.make.log" 2>&1 \
   && "$run" --project "$work/a.chimeraProject" "$pkg" $fw \
   --screenshot $((frames-1))="$work/a.tga" > "$work/a.log" 2>&1 \
   && grep -q "^frames=$frames" "$work/a.log"; then
	report PASS "runs $frames frames in the engine"
else
	report FAIL "runs $frames frames in the engine" "see build/gate/a.log"
fi

# LIVENESS BEFORE ANY COMPARISON. A machine that drew nothing would otherwise
# compare equal to another machine that drew nothing.
nonblack=$(python3 - "$work/a.tga" <<'PY'
import sys
d = open(sys.argv[1], "rb").read()[18:]
print(sum(1 for i in range(0, len(d), 4) if d[i] | d[i+1] | d[i+2]))
PY
)
if [ "${nonblack:-0}" -gt 1000 ]; then
	report PASS "the machine drew a picture" "$nonblack lit pixels"
else
	report FAIL "the machine drew a picture" "only ${nonblack:-0} lit pixels"
fi

# --------------------------------------------------- 3. the digest STREAM
stream() {
	"$root/build/wbx/run-wbx" "$root/build/wbx/pcem.wbx" "$1" "$2" 2>/dev/null \
		| sed -n 's/.*stream=\([0-9a-f]*\).*/\1/p'
}
gw="$work/w"; mkdir -p "$gw"
cp "$roms/ga686bx/6BX.F2a" "$gw/ga686bx_6BX.F2a"
cp "$roms/voodoo3_3000/3k12sd.rom" "$gw/voodoo3_3000_3k12sd.rom"
cp "$roms/awe32.raw" "$gw/awe32.raw"; cp "$roms/mda.rom" "$gw/mda.rom"
cp "$roms/wy700.rom" "$gw/wy700.rom"; cp "$roms/8x12.bin" "$gw/8x12.bin"
printf "%s" "$settings" > "$gw/settings"

s1=$(stream "$gw" "$frames")
s2=$(stream "$gw" "$frames")
if [ -n "$s1" ] && [ "$s1" = "$s2" ]; then
	report PASS "deterministic over two runs" "stream=$s1"
else
	report FAIL "deterministic over two runs" "$s1 vs $s2"
fi

# NEGATIVE CONTROL for the stream: halve the emulated CPU. This is the exact
# change an end-of-run digest did NOT notice (docs/M1B.md 6b), so if the
# stream does not notice it either, the leg is worthless.
sed 's|"cpu":"Pentium II/450"|"cpu":"Pentium II/233"|' "$gw/settings" > "$gw/settings.slow"
mv "$gw/settings" "$gw/settings.fast"; mv "$gw/settings.slow" "$gw/settings"
s3=$(stream "$gw" "$frames")
mv "$gw/settings.fast" "$gw/settings"
if [ -n "$s3" ] && [ "$s3" != "$s1" ]; then
	report PASS "the stream notices a slower CPU" "negative control"
else
	report FAIL "the stream notices a slower CPU" "it did not - the leg is blind"
fi

# ------------------------------------------- 3b. the mouse, and its units
# PCem has NO absolute pointing device - its whole mouse list is two serial,
# two PS/2 and two machine-integrated mice, every one relative - so an absolute
# position is turned into the movement that would reach it. Two things about
# that can be wrong while every other leg here stays green: the difference
# could be taken in wire units instead of pixels (a hundredfold too much
# movement, and the machine still runs), and a jump bigger than one mouse
# report could be truncated (the pointer stops short, and nothing says so).
# Both are arithmetic, so they are checked as arithmetic.
if python3 "$root/tools/check-axes.py" "$here/waterbox.config" \
   "$here/pcem-driver.h" > "$work/axes.log" 2>&1; then
	report PASS "the axis wire matches the driver" "$(tail -1 "$work/axes.log")"
else
	report FAIL "the axis wire matches the driver" "$(cat "$work/axes.log")"
fi

if cc -O1 -Wall -Wextra -o "$work/test-input" "$here/tests/test-input.c" \
   "$here/pcem-input.c" > "$work/test-input.log" 2>&1 \
   && "$work/test-input" >> "$work/test-input.log" 2>&1; then
	report PASS "the mouse arithmetic" "$(tail -1 "$work/test-input.log")"
else
	report FAIL "the mouse arithmetic" "$(tail -3 "$work/test-input.log")"
fi

# AND IT REACHES THE MACHINE. The arithmetic above is a pure function; this is
# the wire. A frame digest cannot see it - a mouse packet sitting in a
# controller's buffer with no guest driver to read it changes the machine and
# draws nothing - so the whole state is hashed instead.
statehash() {
	"$root/build/wbx/run-wbx" "$root/build/wbx/pcem.wbx" "$gw" 400 \
		--state-hash "$@" 2>/dev/null | sed -n 's/^STATEHASH \([0-9a-f]*\).*/\1/p'
}
mqu="$(statehash)"
mpos="$(statehash --axis 200:2=65535)"
mpos2="$(statehash --axis 200:2=65535)"
mrel="$(statehash --axis 200:0=100)"
if [ -z "$mqu" ] || [ -z "$mpos" ]; then
	report FAIL "the position axis reaches the machine" "a run produced no state hash"
elif [ "$mpos" = "$mqu" ]; then
	report FAIL "the position axis reaches the machine" "moving it changed nothing"
elif [ "$mpos" != "$mpos2" ]; then
	report FAIL "the position axis reaches the machine" "not deterministic: $mpos vs $mpos2"
elif [ "$mpos" = "$mrel" ]; then
	report FAIL "the position axis reaches the machine" "indistinguishable from the relative axis"
else
	report PASS "the position axis reaches the machine" "and is deterministic"
fi

# ----------------------------------------- 4. the declared options are real
# Every option offered in waterbox.config must be one the driver accepts. The
# lists are generated from PCem's own tables, but generated is not the same as
# checked, and an option the user can pick that the core then refuses is a
# broken settings page.
opts_bad=0
for cpuname in "Pentium II/233" "Pentium II/450" "Celeron 300"; do
	python3 - "$gw/settings" "$cpuname" <<'PY'
import json, sys
p, cpu = sys.argv[1], sys.argv[2]
d = json.load(open(p)); d["cpu"] = cpu; json.dump(d, open(p, "w"))
PY
	"$root/build/wbx/run-wbx" "$root/build/wbx/pcem.wbx" "$gw" 60 >/dev/null 2>&1 		|| { opts_bad=$((opts_bad+1)); echo "  option refused: cpu=$cpuname"; }
done
python3 - "$gw/settings" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p)); d["cpu"] = "Pentium II/450"; json.dump(d, open(p, "w"))
PY
if [ "$opts_bad" -eq 0 ]; then
	report PASS "declared CPU options resolve"
else
	report FAIL "declared CPU options resolve" "$opts_bad refused"
fi

# NEGATIVE CONTROL: a CPU this machine does NOT take must be refused by name,
# not silently substituted - a silent fallback would make a movie cite a CPU
# the machine never ran.
python3 - "$gw/settings" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p)); d["cpu"] = "8088/4.77"; json.dump(d, open(p, "w"))
PY
if "$root/build/wbx/run-wbx" "$root/build/wbx/pcem.wbx" "$gw" 60 2>&1    | grep -q "error.cpu_not_taken"; then
	report PASS "a wrong CPU is refused by name" "negative control"
else
	report FAIL "a wrong CPU is refused by name" "it was accepted or died silently"
fi
python3 - "$gw/settings" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p)); d["cpu"] = "Pentium II/450"; json.dump(d, open(p, "w"))
PY

# ------------------------------------------- 4b. firmware resolves by hash
# Chimera's Scan Folder is hash-first: FirmwareLocator matches on SHA1 when the
# declaration has one and only falls back to the name. A declaration without
# hashes resolves NOTHING against a folder full of correct ROMs - which is what
# Sergio hit. The requirement in his words is that a single "include
# sub-folders" search matches all firmwares, so that is what this checks.
scanroot="${PCEM_ROM_COLLECTION:-/mnt/c/Users/sergiom/Documents/TAS/firmware/PCem-ROMs}"
if [ -d "$scanroot" ]; then
	if python3 "$root/tools/check-firmware-scan.py" "$here/waterbox.config" \
	   "$scanroot" > "$work/scan.log" 2>&1; then
		report PASS "firmware resolves by hash" \
			"$(sed -n 's/^resolved by hash: //p' "$work/scan.log")"
	else
		report FAIL "firmware resolves by hash" "see build/gate/scan.log"
	fi
else
	report SKIP "firmware resolves by hash" "no ROM collection at $scanroot"
fi

# --------------------------------------- 4c. Auto fits the drive to the disk
# PCem does not refuse a disk the drive cannot reach - it clamps the head at
# the drive's last track and the guest gets read errors - so Auto getting this
# wrong is a confusing failure rather than a loud one.
if python3 "$root/tools/check-auto.py" "$root/build/wbx/run-wbx" \
   "$root/build/wbx/pcem.wbx" "$gw" > "$work/auto.log" 2>&1; then
	report PASS "Auto fits the drive to the disk" "$(tail -1 "$work/auto.log")"
else
	report FAIL "Auto fits the drive to the disk" "$(grep -m1 BAD "$work/auto.log")"
fi

# NEGATIVE CONTROL: a drive named explicitly must OVERRIDE Auto, or the
# setting is decorative and a person cannot pick a drive at all.
python3 - "$gw/settings" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p)); d["driveAType"] = '5.25" 360k'
json.dump(d, open(p, "w"))
PY
printf '{"floppy_a":["big.img"]}' > "$gw/slots"
python3 -c "open('$gw/big.img','wb').write(b'\0'*2949120)"
forced=$("$root/build/wbx/run-wbx" "$root/build/wbx/pcem.wbx" "$gw" 2 --drive-types 2>/dev/null \
	| sed -n 's/^DRIVES a=\([0-9]*\).*/\1/p')
rm -f "$gw/slots" "$gw/big.img"
python3 - "$gw/settings" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p)); d["driveAType"] = "Auto"
json.dump(d, open(p, "w"))
PY
if [ "${forced:-}" = "1" ]; then
	report PASS "a named drive overrides Auto" "negative control"
else
	report FAIL "a named drive overrides Auto" "got type ${forced:-none}, wanted 1"
fi

# ------------------ 4c-bis. every preset reaches the machine, and boots
# The leg 1c above reads the DECLARATION. This one resolves each preset the way
# the wizard does and runs it, and asks two different questions:
#
#   * did the values REACH the machine? A per-device value the driver drops
#     leaves PCem's own default in place, so the machine boots, the picture
#     looks right and every digest matches - because the default is what this
#     core did before these settings existed. A boot leg alone therefore cannot
#     fail for the thing most likely to break (gates.md B), so what is read is
#     GetComposedConfig: the .cfg PCem was actually handed.
#   * does it reach a BIOS SCREEN? Liveness is not a stable digest - a machine
#     stuck at frame 1 is perfectly deterministic - so the picture has to have
#     CHANGED across the run as well as be drawn at the end.
#
# Proven to bite: with compose_device_sections() commented out, this reported
# 18 problems across all five presets, naming every device key that had gone
# missing. 9000 frames is not arbitrary either - at 2000 the Compaq Deskpro 386
# is still counting memory and has 361 lit pixels.
if python3 "$root/tools/check-preset-boots.py" "$here/waterbox.config" \
   "$root/build/wbx/run-wbx" "$root/build/wbx/pcem.wbx" "$roms" \
   "$work/presets" 9000 > "$work/preset-boots.log" 2>&1; then
	report PASS "every preset reaches the machine and boots" \
		"$(tail -1 "$work/preset-boots.log")"
else
	report FAIL "every preset reaches the machine and boots" \
		"$(grep -m1 BAD "$work/preset-boots.log")"
fi

# ------------------------------------------- 4d. a real game, on a real 1981 PC
# Every other leg runs a Pentium II. This one boots Alley Cat (1984) on an IBM
# PC 5150 with CGA off a 180 KB single-sided disk, which is the other end of
# the 93 machines and the end DOSBox-X cannot do.
#
# The liveness check here is deliberately NOT a stable digest: a stuck machine
# is perfectly deterministic, and this project has been caught by that three
# times. It requires the picture to CHANGE across the run.
game="${PCEM_ALLEYCAT:-/mnt/c/Users/sergiom/Documents/TAS/roms/dos/alleyCat/disk1.img}"
pcrom="${PCEM_ROM_COLLECTION:-/mnt/c/Users/sergiom/Documents/TAS/firmware/PCem-ROMs}/ibmpc/pc102782.bin"
if [ -f "$game" ] && [ -f "$pcrom" ]; then
	ac="$work/alleycat"; mkdir -p "$ac"
	cp "$pcrom" "$ac/ibmpc_pc102782.bin"
	cp "${PCEM_ROM_COLLECTION:-/mnt/c/Users/sergiom/Documents/TAS/firmware/PCem-ROMs}/mda.rom" "$ac/mda.rom"
	cp "$game" "$ac/disk1.img"
	python3 - "$ac" <<'PY'
import json, sys
d = sys.argv[1]
json.dump({"system": "x86 PC", "machine": "ibmpc - [8088] IBM PC",
           "cpu": "8088/4.77", "memSizeKB": 640, "videoCard": "cga - CGA",
           "soundCard": "none - None", "hddController": "none - None",
           "driveAType": "Auto", "cdDrive": "None",
           "fpsNumerator": 100, "fpsDenominator": 1}, open(d + "/settings", "w"))
json.dump({"floppy_a": ["disk1.img"]}, open(d + "/slots", "w"))
PY
	# Auto must fit a 5.25" 360k drive (type 1) to a 180 KB disk - a drive
	# nobody would have guessed, which is what makes this a real test of it.
	dt=$("$root/build/wbx/run-wbx" "$root/build/wbx/pcem.wbx" "$ac" 2 --drive-types 2>/dev/null \
		| sed -n 's/^DRIVES a=\([0-9]*\).*/\1/p')
	if [ "${dt:-}" = "1" ]; then
		report PASS "Auto fits a 180 KB disk" "5.25\" 360k"
	else
		report FAIL "Auto fits a 180 KB disk" "fitted type ${dt:-none}, wanted 1"
	fi

	# Boot, answer the joystick prompt and the skill menu, and require the
	# picture to keep changing once the game is up.
	distinct=$("$root/build/wbx/run-wbx" "$root/build/wbx/pcem.wbx" "$ac" 60000 \
		--press 12500=48 --press 19500=36 --press 42000=56 \
		--digests --every 250 2>/dev/null \
		| awk 'NR>1{print $3}' | tail -40 | sort -u | wc -l)
	if [ "${distinct:-0}" -ge 20 ]; then
		report PASS "Alley Cat boots and animates" "$distinct distinct frames of the last 40"
	else
		report FAIL "Alley Cat boots and animates" "only ${distinct:-0} distinct frames - stuck?"
	fi
else
	report SKIP "Alley Cat boots and animates" "no game image at $game"
fi

# --------------------------- 4e. hard disks: the bytes have to SURVIVE
# The claim is not "a write did not crash". It is that a guest write is held,
# leaves through the save-data channel, goes back in as the seed, and is read
# by the machine on the other side. So the proof is a ROUND TRIP, checked on
# the bytes and not on the screen:
#
#   run 1  a boot sector writes a magic string to LBA 1 of a blank disk,
#          and the export must contain it;
#   run 2  a different boot sector, seeded with run 1's EXPORT, reads LBA 1
#          and copies it to LBA 2 only if it matches - so the magic at LBA 2
#          of run 2's export cannot exist unless the machine read the seed.
#
# The differential is run 2's boot sector against a FRESH blank disk, where
# LBA 2 must stay zero. Without it, an overlay that simply smeared the magic
# over the disk would pass.
if sh "$root/tools/make-hdd-probe.sh" "$work/hdd" > "$work/hdd-probe.log" 2>&1; then
	report PASS "the disk probes assemble"
else
	report FAIL "the disk probes assemble" "see build/gate/hdd-probe.log"
fi

hdd_settings() {
	python3 - "$1" <<'HDDSET'
import json, sys
d = sys.argv[1]
json.dump({"system": "x86 PC", "machine": "ga686bx - [Slot 1] Gigabyte GA-686BX",
           "cpu": "Pentium II/450", "fpu": "builtin", "dynarec": True,
           "memSizeKB": 16384, "videoCard": "v3_3000 - 3DFX Voodoo 3 3000",
           "soundCard": "none - None", "hddController": "ide - [IDE] Standard IDE",
           "mouseType": "2-button mouse (PS/2)", "driveAType": "Auto",
           "driveBType": "None", "cdDrive": "None", "videoSpeed": "Fast VLB/PCI",
           "fpsNumerator": 100, "fpsDenominator": 1}, open(d + "/settings", "w"))
json.dump({"floppy_a": ["boot.img"], "hdd": ["disk.img"]}, open(d + "/slots", "w"))
HDDSET
}

hdd_run() {  # <workdir> <floppy> <disk image to seed from> <export dir>
	rm -rf "$1"; mkdir -p "$1" "$4"
	cp "$gw/ga686bx_6BX.F2a" "$gw/voodoo3_3000_3k12sd.rom" "$gw/awe32.raw" \
	   "$gw/mda.rom" "$1/"
	cp "$2" "$1/boot.img"
	cp "$3" "$1/disk.img"
	hdd_settings "$1"
	"$root/build/wbx/run-wbx" "$root/build/wbx/pcem.wbx" "$1" 3000 \
		--hdd-stats --savedata-out "$4"
}

magic_at() {  # <image> <lba> -> "yes" or "no"
	python3 - "$1" "$2" <<'HDDMAGIC'
import sys
off = int(sys.argv[2]) * 512
d = open(sys.argv[1], "rb").read(off + 16)
print("yes" if d[off:off + 16] == b"CHIMERA-PCEM-HD!" else "no")
HDDMAGIC
}

hdd_run "$work/hdd/w1" "$work/hdd/writer.img" "$work/hdd/blank.img" \
	"$work/hdd/out1" > "$work/hdd1.log" 2>&1 || true
if [ -f "$work/hdd/out1/disk.img" ] \
   && [ "$(magic_at "$work/hdd/out1/disk.img" 1)" = "yes" ]; then
	report PASS "a guest write leaves as save data" \
		"$(sed -n 's/^HDD 0 .*held_blocks=\([0-9]*\).*/\1 block(s) held/p' "$work/hdd1.log")"
else
	report FAIL "a guest write leaves as save data" "no magic at LBA 1; see build/gate/hdd1.log"
fi

hdd_run "$work/hdd/w2" "$work/hdd/reader.img" "$work/hdd/out1/disk.img" \
	"$work/hdd/out2" > "$work/hdd2.log" 2>&1 || true
hdd_run "$work/hdd/w3" "$work/hdd/reader.img" "$work/hdd/blank.img" \
	"$work/hdd/out3" > "$work/hdd3.log" 2>&1 || true
seeded="no"; control="yes"
[ -f "$work/hdd/out2/disk.img" ] && seeded=$(magic_at "$work/hdd/out2/disk.img" 2)
[ -f "$work/hdd/out3/disk.img" ] && control=$(magic_at "$work/hdd/out3/disk.img" 2)
if [ "$seeded" = "yes" ] && [ "$control" = "no" ]; then
	report PASS "an exported disk seeds the next run" "and a blank one does not"
else
	report FAIL "an exported disk seeds the next run" \
		"seeded=$seeded control=$control (the control must be no)"
fi

# The overlay is SPARSE: a 10 MB blank disk with one sector written must hold
# one 4 KiB block, not the disk. This is the leg that notices the day somebody
# turns the overlay back into a copy.
held=$(sed -n 's/^HDD 0 .*held_blocks=\([0-9]*\).*/\1/p' "$work/hdd1.log")
if [ -n "${held:-}" ] && [ "$held" -ge 1 ] && [ "$held" -le 8 ]; then
	report PASS "the overlay is sparse" "$held block(s) for one sector written"
else
	report FAIL "the overlay is sparse" "held ${held:-none} blocks"
fi

# --------------------------- 4f. a written disk block is MACHINE STATE
# If it were not, a rewind past a write would leave the disk ahead of the
# machine and every re-record after it would be wrong. The leg needs the disk
# to have CHANGED between the state and the end of the run, or it proves
# nothing, so that is asserted too.
st=$("$root/build/wbx/run-wbx" "$root/build/wbx/pcem.wbx" "$work/hdd/w1" 3000 \
	--state-roundtrip 300 2>/dev/null | sed -n 's/^STATE //p')
sv=$(printf '%s' "$st" | sed -n 's/.*disk_at_save=\([0-9a-f]*\).*/\1/p')
en=$(printf '%s' "$st" | sed -n 's/.*disk_at_end=\([0-9a-f]*\).*/\1/p')
ld=$(printf '%s' "$st" | sed -n 's/.*disk_after_load=\([0-9a-f]*\).*/\1/p')
r1=$(printf '%s' "$st" | sed -n 's/.*replay=\([0-9a-f]*\)\/[0-9a-f]*.*/\1/p')
r2=$(printf '%s' "$st" | sed -n 's/.*replay=[0-9a-f]*\/\([0-9a-f]*\).*/\1/p')
if [ -n "${sv:-}" ] && [ "$sv" != "$en" ] && [ "$ld" = "$sv" ] && [ "$r1" = "$r2" ]; then
	report PASS "the disk rewinds with the machine" "and the replay is identical"
else
	report FAIL "the disk rewinds with the machine" "$st"
fi

# ------------------------------- 4g. geometry comes out of the image
# PCem keeps C/H/S in its config and NOTHING in the emulation core derives it
# (hdd_load hands hdc[d] straight to ide.c as the drive's identity), so a zero
# there is a drive of no sectors and "Auto" has to mean something. The blank
# disk is 63/16/20 by construction and the composed .cfg has to say so.
cfg=$("$root/build/wbx/run-wbx" "$root/build/wbx/pcem.wbx" "$work/hdd/w1" 2 \
	--dump-cfg 2>/dev/null)
geom=$(printf '%s\n' "$cfg" | sed -n 's/^hdc_\(sectors\|heads\|cylinders\) = /\1=/p' | tr '\n' ' ')
if [ "$geom" = "sectors=63 heads=16 cylinders=20 " ]; then
	report PASS "Auto derives the disk geometry" "63/16/20"
else
	report FAIL "Auto derives the disk geometry" "got [$geom]"
fi

# NEGATIVE CONTROL: Custom must override it, or the three numbers are
# decorative and an image Auto cannot read is unusable.
python3 - "$work/hdd/w1/settings" <<'HDDCUST'
import json, sys
p = sys.argv[1]; d = json.load(open(p))
d["hddGeometry"] = "Custom"; d["hddSectors"] = 17
d["hddHeads"] = 15; d["hddCylinders"] = 40
json.dump(d, open(p, "w"))
HDDCUST
cfg=$("$root/build/wbx/run-wbx" "$root/build/wbx/pcem.wbx" "$work/hdd/w1" 2 \
	--dump-cfg 2>/dev/null)
geom=$(printf '%s\n' "$cfg" | sed -n 's/^hdc_\(sectors\|heads\|cylinders\) = /\1=/p' | tr '\n' ' ')
if [ "$geom" = "sectors=17 heads=15 cylinders=40 " ]; then
	report PASS "Custom geometry overrides Auto" "negative control"
else
	report FAIL "Custom geometry overrides Auto" "got [$geom]"
fi

# ------------------------ 4h2. the CPU's clock is the project's to set
# PCem's fastest Pentium II is the /450 (chimera#194). "CPU Clock (MHz)" runs
# the chosen CPU at another clock, and the claim is about what the MACHINE then
# is, so the machine is asked: a boot sector counts the time stamp counter
# across 18 ticks of the BIOS's timer - 18 * 65536 periods of the 1.193182 MHz
# PIT - and writes the count to the hard disk, where the export is read. The
# harness also says what clock the core believes it has, and the two must
# agree; neither alone would do (the core's belief is the setting read back).
#
#   900   twice the chip's own clock
#   2000  the limit: the most PCem's timers hold, and the BIOS still has to POST
#   none  the chip's own 450 - the control, without which "the guest measures
#         what was set" could be a probe that measures the setting
#   2001  refused by name, not clamped: a movie must not cite a clock the
#         machine did not run at
clock_run() {  # <MHz, or "none"> -> "<the core's clock in Hz> <what the guest measured in MHz>"
	cw="$work/clock/w$1"; co="$work/clock/o$1"
	rm -rf "$cw" "$co"; mkdir -p "$cw" "$co"
	cp "$gw/ga686bx_6BX.F2a" "$gw/voodoo3_3000_3k12sd.rom" "$gw/awe32.raw" "$gw/mda.rom" "$cw/"
	cp "$work/hdd/clock.img" "$cw/boot.img"
	cp "$work/hdd/blank.img" "$cw/disk.img"
	hdd_settings "$cw"
	python3 - "$cw/settings" "$1" <<'CLOCKSET'
import json, sys
p, mhz = sys.argv[1], sys.argv[2]
d = json.load(open(p))
if mhz != "none":
    d["cpuClockMHz"] = int(mhz)
json.dump(d, open(p, "w"))
CLOCKSET
	"$root/build/wbx/run-wbx" "$root/build/wbx/pcem.wbx" "$cw" 3000 \
		--savedata-out "$co" > "$work/clock$1.log" 2>&1 || true
	python3 - "$work/clock$1.log" "$co/disk.img" <<'CLOCKREAD'
import os, re, struct, sys
log = open(sys.argv[1], errors="replace").read()
m = re.search(r"^CPU clock_hz=(\d+)", log, re.M)
core = m.group(1) if m else "0"
guest = "0"
if os.path.exists(sys.argv[2]):
    d = open(sys.argv[2], "rb").read(1024)[512:]
    if d[:16] == b"CHIMERA-PCEM-HD!":
        guest = "%.2f" % (struct.unpack("<Q", d[16:24])[0] * 1193182 / (18 * 65536) / 1e6)
print(core, guest)
CLOCKREAD
}
clock_is() {  # <"core guest"> <MHz> -> true when both are that clock, the guest's within 1%
	python3 - "$1" "$2" <<'CLOCKIS'
import sys
core, guest = sys.argv[1].split()
want = float(sys.argv[2])
sys.exit(0 if int(core) == int(want * 1e6) and abs(float(guest) - want) <= want / 100 else 1)
CLOCKIS
}

c900=$(clock_run 900)
c2000=$(clock_run 2000)
cown=$(clock_run none)
if clock_is "$c900" 900 && clock_is "$c2000" 2000; then
	report PASS "a CPU clock setting is the clock the guest measures" \
		"900 -> ${c900#* } MHz, 2000 -> ${c2000#* } MHz"
else
	report FAIL "a CPU clock setting is the clock the guest measures" \
		"900 -> [$c900], 2000 -> [$c2000] (the core's Hz, the guest's MHz)"
fi
if clock_is "$cown" 450; then
	report PASS "with no clock set the guest measures the CPU's own" "${cown#* } MHz, negative control"
else
	report FAIL "with no clock set the guest measures the CPU's own" "got [$cown]"
fi
clock_run 2001 > /dev/null
if grep -q "error.bad_clock[^0-9]2001" "$work/clock2001.log"; then
	report PASS "a clock past the limit is refused by name" "negative control"
else
	report FAIL "a clock past the limit is refused by name" "see build/gate/clock2001.log"
fi

# ------------------- 4i. the whole route, through the engine and a project
# Every leg above drives the core through run-wbx, which is the guest ABI and
# nothing else. A user's disk travels further than that: a project file names
# it in the hdd slot, the engine mounts it by path, the driver finds it in the
# "slots" mount, and Emulator > Export Save Data pulls it back out through
# ce_session_savedata_read. A slot is invisible to every other leg here,
# because a run without a project has no slots mount at all.
if [ -x "$run" ] && [ -f "$pkg" ]; then
	pj="$work/hdd/project"; rm -rf "$pj"; mkdir -p "$pj/files" "$pj/out"
	cp "$work/hdd/writer.img" "$pj/files/boot.img"
	cp "$work/hdd/blank.img" "$pj/files/disk.img"
	if python3 "$here/tests/make-project.py" "$pkg" "$pj/p.chimeraProject" 3000 \
		--setting "machine=ga686bx - [Slot 1] Gigabyte GA-686BX" \
		--setting "cpu=Pentium II/450" --setting "fpu=builtin" \
		--setting "memSizeKB=16384" \
		--setting "videoCard=v3_3000 - 3DFX Voodoo 3 3000" \
		--setting "soundCard=none - None" \
		--setting "hddController=ide - [IDE] Standard IDE" \
		--setting "cdDrive=None" --setting "driveBType=None" \
		--setting "videoSpeed=Fast VLB/PCI" \
		--file "floppy_a=$pj/files/boot.img" --file "hdd=$pj/files/disk.img" \
		--firmware "ga686bx_6BX.F2a=$roms/ga686bx/6BX.F2a" \
		--firmware "voodoo3_3000_3k12sd.rom=$roms/voodoo3_3000/3k12sd.rom" \
		--firmware "mda.rom=$roms/mda.rom" > "$work/project.log" 2>&1 \
	   && "$run" --project "$pj/p.chimeraProject" "$pkg" --files "$pj/files" \
		--firmware "ga686bx_6BX.F2a=$roms/ga686bx/6BX.F2a" \
		--firmware "voodoo3_3000_3k12sd.rom=$roms/voodoo3_3000/3k12sd.rom" \
		--firmware "mda.rom=$roms/mda.rom" \
		--export-savedata "$pj/out" >> "$work/project.log" 2>&1 \
	   && grep -q "^savedata=1" "$work/project.log" \
	   && [ "$(magic_at "$pj/out/disk.img" 1)" = "yes" ]; then
		report PASS "a project's disk exports through the engine" \
			"$(stat -c %s "$pj/out/disk.img") bytes"
	else
		report FAIL "a project's disk exports through the engine" \
			"see build/gate/project.log"
	fi
else
	report SKIP "a project's disk exports through the engine" "no chimera-run"
fi

# ----------------------- 4h. a big seeded disk costs nothing until written
# The whole point of the sparse overlay, and the number the state cost rests
# on: a 4121 MB Windows XP image must not put 4121 MB anywhere, and a state
# taken at the first frame must not know about it. Skipped when there is no
# such image on this machine.
xpimg="${PCEM_XP_IMAGE:-$root/build/xp/winxp-desktop.img}"
if [ -f "$xpimg" ]; then
	xw="$work/hdd/xp"; rm -rf "$xw"; mkdir -p "$xw"
	cp "$gw/ga686bx_6BX.F2a" "$gw/voodoo3_3000_3k12sd.rom" "$gw/awe32.raw" \
	   "$gw/mda.rom" "$xw/"
	ln -sf "$(cd "$(dirname "$xpimg")" && pwd)/$(basename "$xpimg")" "$xw/winxp.img"
	python3 - "$xw" <<'HDDXP'
import json, sys
d = sys.argv[1]
json.dump({"system": "x86 PC", "machine": "ga686bx - [Slot 1] Gigabyte GA-686BX",
           "cpu": "Pentium II/450", "fpu": "builtin", "dynarec": True,
           "memSizeKB": 262144, "videoCard": "v3_3000 - 3DFX Voodoo 3 3000",
           "soundCard": "sbawe32 - Sound Blaster AWE32",
           "hddController": "ide - [IDE] Standard IDE",
           "mouseType": "2-button mouse (PS/2)", "driveAType": "3.5\" 2.88M",
           "driveBType": "5.25\" 1.2M", "cdDrive": "None",
           "videoSpeed": "Fast VLB/PCI", "fpsNumerator": 100,
           "fpsDenominator": 1}, open(d + "/settings", "w"))
json.dump({"hdd": ["winxp.img"]}, open(d + "/slots", "w"))
HDDXP
	xbytes=$("$root/build/wbx/run-wbx" "$root/build/wbx/pcem.wbx" "$xw" 20 \
		--state-every 1000 2>/dev/null \
		| sed -n 's/^STATESIZE frame=0 bytes=\([0-9]*\).*/\1/p')
	xgeom=$("$root/build/wbx/run-wbx" "$root/build/wbx/pcem.wbx" "$xw" 2 --dump-cfg 2>/dev/null \
		| sed -n 's/^hdc_\(sectors\|heads\|cylinders\) = /\1=/p' | tr '\n' ' ')
	if [ -n "${xbytes:-}" ] && [ "$xbytes" -lt 33554432 ] \
	   && [ "$xgeom" = "sectors=63 heads=16 cylinders=8374 " ]; then
		report PASS "a 4 GiB seed costs nothing" \
			"state $((xbytes / 1048576)) MiB, geometry 63/16/8374"
	else
		report FAIL "a 4 GiB seed costs nothing" "state ${xbytes:-?} bytes, geometry [$xgeom]"
	fi
else
	report SKIP "a 4 GiB seed costs nothing" "no XP image at $xpimg"
fi

# ------------------- 4j. an AT-class machine POSTs without asking for F1
# An AT keeps its equipment list in CMOS, and a BIOS that finds one floppy
# drive where the CMOS says two stops at "162-System Options Not Set-(Run
# SETUP)" and waits for F1. Every AT-class machine did that until the driver
# started editing the CMOS to describe the machine the settings built.
#
# The assertion is not the text on the screen. It is that the machine got far
# enough to BOOT: the marker probe fills the screen with '#', which no POST
# stop can do. Measured: 81,479 lit pixels when it boots, 1,932 when it stops
# at 162 - so the threshold is nowhere near either.
atrom="$roms/ibmat/62x0820.u27"
if [ -f "$atrom" ]; then
	at="$work/hdd/at"; rm -rf "$at"; mkdir -p "$at"
	cp "$roms/ibmat/62x0820.u27" "$at/ibmat_62x0820.u27"
	cp "$roms/ibmat/62x0821.u47" "$at/ibmat_62x0821.u47"
	cp "$gw/mda.rom" "$at/mda.rom"
	cp "$roms/ibm_vga.bin" "$at/ibm_vga.bin"
	cp "$work/hdd/marker.img" "$at/boot.img"
	python3 - "$at" <<'ATSET'
import json, sys
d = sys.argv[1]
json.dump({"system": "x86 PC", "machine": "ibmat - [286] IBM AT",
           "cpu": "286/6", "fpu": "none", "dynarec": False, "memSizeKB": 640,
           "videoCard": "vga - VGA", "soundCard": "none - None",
           "hddController": "none - None", "cdDrive": "None",
           "driveAType": "Auto", "driveBType": "None",
           "fpsNumerator": 100, "fpsDenominator": 1}, open(d + "/settings", "w"))
json.dump({"floppy_a": ["boot.img"]}, open(d + "/slots", "w"))
ATSET
	"$root/build/wbx/run-wbx" "$root/build/wbx/pcem.wbx" "$at" 6000 \
		--shot 5999="$at/s.ppm" > "$work/at.log" 2>&1 || true
	lit=0
	[ -f "$at/s.ppm" ] && lit=$(python3 - "$at/s.ppm" <<'ATLIT'
import sys
f = open(sys.argv[1], "rb"); f.readline()
w, h = map(int, f.readline().split()); f.readline()
d = f.read()
print(sum(1 for i in range(0, len(d), 3) if d[i] | d[i + 1] | d[i + 2]))
ATLIT
)
	if [ "${lit:-0}" -gt 20000 ]; then
		report PASS "an IBM AT POSTs without asking for F1" "$lit lit pixels"
	else
		report FAIL "an IBM AT POSTs without asking for F1" \
			"only ${lit:-0} lit pixels - it is sitting at a POST stop"
	fi
else
	report SKIP "an IBM AT POSTs without asking for F1" "no ibmat ROMs at $roms/ibmat"
fi

# ------------------------------------------------ 4k. CD Swap (chimera#807)
# A project's cdrom slot holds up to 16 CDs, and the CD Swap button puts the
# next one in the drive. Two small discs made here (tests/cd-swap/make-iso.py,
# one file, MARKER.TXT, starting "A" on one and "B" on the other), both in the
# slot, and the test program's floppy (tests/cd-swap/cdswap.asm), which every
# eight BIOS ticks asks the drive (the secondary channel's master, CD-ROM
# Channel 2) TEST UNIT READY, counts the NOT READY and UNIT ATTENTION answers
# (with REQUEST SENSE), and reads MARKER.TXT, keeping at 0600h what it found.
# CD Swap is pressed at frames CDS1 and CDS2: the program reads A, then B,
# then A again, and each swap is told to the machine as PCem's own CD-ROM
# menu tells it: one UNIT ATTENTION more a swap than the run without them.
CDF=3600 CDS1=2800 CDS2=3200 CDMID=3000
cs="$work/cdswap"; rm -rf "$cs"; mkdir -p "$cs"
if ! sh "$root/tests/cd-swap/build.sh" "$cs/files" > "$work/cdswap-build.log" 2>&1; then
	report FAIL "CD Swap: the test files build" "see build/gate/cdswap-build.log"
else
	cdbtn=$(python3 -c "import json, sys; print(json.load(open(sys.argv[1]))['input']['buttons'].index('CD Swap'))" "$here/waterbox.config")
	cdset='{"system":"x86 PC","machine":"ga686bx - [Slot 1] Gigabyte GA-686BX","cpu":"Pentium II/450","fpu":"builtin","dynarec":true,"memSizeKB":16384,"videoCard":"v3_3000 - 3DFX Voodoo 3 3000","soundCard":"none - None","hddController":"ide - [IDE] Standard IDE","mouseType":"2-button mouse (PS/2)","driveAType":"Auto","driveBType":"None","videoSpeed":"Fast VLB/PCI","fpsNumerator":100,"fpsDenominator":1}'
	# cd_run <name> <discs: "discA.iso" or "discA.iso discB.iso"> [run-wbx options]:
	# a run in $cs/<name>, its memory in $cs/<name>.ram, its output in $cs/<name>.txt
	cd_run() {
		n=$1 discs=$2; shift 2
		rm -rf "$cs/$n"; mkdir -p "$cs/$n"
		cp "$gw/ga686bx_6BX.F2a" "$gw/voodoo3_3000_3k12sd.rom" "$gw/mda.rom" "$cs/files/cdswap.img" "$cs/$n/"
		for x in $discs; do cp "$cs/files/$x" "$cs/$n/"; done
		printf '%s' "$cdset" > "$cs/$n/settings"
		python3 -c "import json, sys; print(json.dumps({'floppy_a': ['cdswap.img'], 'cdrom': sys.argv[1:]}))" $discs > "$cs/$n/slots"
		"$root/build/wbx/run-wbx" "$root/build/wbx/pcem.wbx" "$cs/$n" "$CDF" --dump-ram "$cs/$n.ram" "$@" \
			> "$cs/$n.txt" 2> "$cs/$n.err" || true
	}
	swaps="--press $CDS1=$cdbtn --press $CDS2=$cdbtn"
	cd_run swap "discA.iso discB.iso" $swaps --digests
	cd_run noswap "discA.iso discB.iso" --digests
	cd_run one "discA.iso" $swaps --digests
	cd_run one-none "discA.iso" --digests
	cd_run rerecord "discA.iso discB.iso" $swaps --rerecord
	cd_run first "discA.iso discB.iso" $swaps --save-state "$CDMID=$cs/mid.state"
	cd_run second "discA.iso discB.iso" $swaps --load-state "$CDMID=$cs/mid.state" --digests
	cdres=$(python3 - "$cs" "$CDS1" "$CDMID" <<'PY'
import struct, sys
d, first, mid = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
def block(name):
    try:
        r = open("%s/%s.ram" % (d, name), "rb").read()
    except OSError:
        return None
    if r[0x60c:0x610] != b"CDS1":
        return None
    marker, result, nr, ua, reads, n = struct.unpack_from("<BBHHHB", r, 0x600)
    return r[0x610:0x610 + n].decode("latin-1"), nr, ua, reads
def digests(name):
    return [l.split()[2] for l in open("%s/%s.txt" % (d, name)) if l.startswith("frame ")]
def stream(name):
    for l in open("%s/%s.txt" % (d, name)):
        if l.startswith("RESULT "):
            return l.split("stream=")[1].split()[0]
ram = lambda name: open("%s/%s.ram" % (d, name), "rb").read()
w, n, o = block("swap"), block("noswap"), block("one")
before = digests("swap")[:first] == digests("noswap")[:first] and len(digests("swap")) > first
after = digests("swap")[first:] != digests("noswap")[first:]
aba = w is not None and n is not None and w[0] == "ABA" and n[0] == "A" and w[1] == n[1] and w[2] == n[2] + 2
one = o is not None and o[0] == "A" and ram("one") == ram("one-none") and digests("one") == digests("one-none")
rr = ram("rerecord") == ram("swap") and stream("rerecord") == stream("swap")
second = ram("second") == ram("swap") and digests("second") == digests("swap")[mid:]
print("A-B-A %s read %s, NOT READY %s, UNIT ATTENTION %s, %s reads; without the swaps %s, %s, %s; "
      "the frames before the first swap the same: %s; one CD: read %s, the presses change nothing: %s"
      % ("ok" if aba and before and after and one else "bad", *(w or ("?",) * 4), *((n or ("?",) * 4)[:3]),
         before, (o or ("?",))[0], one))
print("STATES %s a state around every frame: %s; a state saved at frame %d, loaded by another process: %s"
      % ("ok" if rr and second else "bad", rr, mid, second))
PY
) || true
	aba=$(printf '%s\n' "$cdres" | sed -n 's/^A-B-A //p')
	if [ "${aba%% *}" = ok ]; then
		report PASS "CD Swap: A, then B, then A" "${aba#ok }"
	else
		report FAIL "CD Swap: A, then B, then A" "${aba:-no result} (see build/gate/cdswap)"
	fi
	st=$(printf '%s\n' "$cdres" | sed -n 's/^STATES //p')
	if [ "${st%% *}" = ok ]; then
		report PASS "CD Swap: through savestates" "${st#ok }"
	else
		report FAIL "CD Swap: through savestates" "${st:-no result} (see build/gate/cdswap)"
	fi
	# The engine: a project with the test floppy and both discs in the cdrom
	# slot, and a movie pressing CD Swap at the same frames, played by
	# chimera-run: the program read A, B, A, and System RAM is run-wbx's.
	if [ -x "$run" ] && [ -f "$pkg" ]; then
		cj="$cs/project"; mkdir -p "$cj"
		cp "$cs/files/cdswap.img" "$cs/files/discA.iso" "$cs/files/discB.iso" "$cj/"
		if python3 "$here/tests/make-project.py" "$pkg" "$cj/p.chimeraProject" "$CDF" \
			--setting "machine=ga686bx - [Slot 1] Gigabyte GA-686BX" --setting "cpu=Pentium II/450" \
			--setting "fpu=builtin" --setting "memSizeKB=16384" --setting "videoCard=v3_3000 - 3DFX Voodoo 3 3000" \
			--setting "soundCard=none - None" --setting "hddController=ide - [IDE] Standard IDE" \
			--setting "mouseType=2-button mouse (PS/2)" --setting "driveBType=None" --setting "videoSpeed=Fast VLB/PCI" \
			--file "floppy_a=$cj/cdswap.img" --file "cdrom=$cj/discA.iso" --file "cdrom=$cj/discB.iso" \
			--firmware "ga686bx_6BX.F2a=$roms/ga686bx/6BX.F2a" \
			--firmware "voodoo3_3000_3k12sd.rom=$roms/voodoo3_3000/3k12sd.rom" \
			--firmware "mda.rom=$roms/mda.rom" --press "$CDS1=$cdbtn" --press "$CDS2=$cdbtn" > "$cj/make.log" 2>&1 \
		   && "$run" --project "$cj/p.chimeraProject" "$pkg" --files "$cj" \
			--firmware "ga686bx_6BX.F2a=$roms/ga686bx/6BX.F2a" \
			--firmware "voodoo3_3000_3k12sd.rom=$roms/voodoo3_3000/3k12sd.rom" \
			--firmware "mda.rom=$roms/mda.rom" --frames "$CDF" --dump "System RAM=$cj/engine.ram" > "$cj/run.log" 2>&1; then
			seen=$(python3 -c "import sys; r=open(sys.argv[1],'rb').read(); print(r[0x610:0x610+r[0x608]].decode('latin-1') if r[0x60c:0x610] == b'CDS1' else '?')" "$cj/engine.ram" 2>/dev/null || true)
			if [ "$seen" = ABA ] && cmp -s "$cj/engine.ram" "$cs/swap.ram"; then
				report PASS "CD Swap through the engine" "chimera-run --project: two CDs in the slot, a movie pressing CD Swap twice; read A, B, A; System RAM is run-wbx's"
			else
				report FAIL "CD Swap through the engine" "read '$seen'; System RAM run-wbx's: $(cmp -s "$cj/engine.ram" "$cs/swap.ram" && echo yes || echo no) (see build/gate/cdswap/project)"
			fi
		else
			report FAIL "CD Swap through the engine" "$(tail -1 "$cj/make.log" "$cj/run.log" | tr '\n' ' ')"
		fi
	else
		report SKIP "CD Swap through the engine" "no chimera-run"
	fi
fi

# ------------------------------- 4l. the CMOS clock is clockStart (chimera#848)
# Without a default .nvr (ga686bx), Award BIOS saw an empty CMOS and fell back
# to 1998-01-01 (which fails Windows XP's date check). clockStart seeds the CMOS
# RTC and PCem's internal clock in UTC, defaulting to 2002-01-01 00:00:00.
rtc_check() {  # <workdir> <clockStart or "none"> <wantDate> <wantHourMin or "">
	rw="$work/rtc/w_$1"; ro="$work/rtc/o_$1"
	rm -rf "$rw" "$ro"; mkdir -p "$rw" "$ro"
	cp "$gw/ga686bx_6BX.F2a" "$gw/voodoo3_3000_3k12sd.rom" "$gw/awe32.raw" "$gw/mda.rom" "$rw/"
	cp "$work/hdd/rtc.img" "$rw/boot.img"
	cp "$work/hdd/blank.img" "$rw/disk.img"
	hdd_settings "$rw"
	if [ "$2" != "none" ]; then
		python3 - "$rw/settings" "$2" <<'RTCSET'
import json, sys
p, ts = sys.argv[1], int(sys.argv[2])
d = json.load(open(p))
d["clockStart"] = ts
json.dump(d, open(p, "w"))
RTCSET
	fi
	"$root/build/wbx/run-wbx" "$root/build/wbx/pcem.wbx" "$rw" 2500 \
		--savedata-out "$ro" > "$work/rtc_$1.log" 2>&1 || true
	python3 - "$ro/disk.img" "$3" "$4" <<'RTCREAD'
import os, sys
img, want_date, want_hm = sys.argv[1:4]
if not os.path.exists(img):
    sys.exit(1)
d = open(img, "rb").read(1024)[512:]
if d[:16] != b"CHIMERA-PCEM-HD!":
    sys.exit(1)
got_date = "%02x%02x-%02x-%02x" % (d[16], d[17], d[18], d[19])
got_hm = "%02x:%02x" % (d[21], d[22])
date_cf, time_cf = d[20], d[25]
if date_cf != 0 or time_cf != 0 or got_date != want_date:
    print("FAIL got date=%s time=%s cf=%d/%d want=%s %s" % (got_date, got_hm, date_cf, time_cf, want_date, want_hm), file=sys.stderr)
    sys.exit(1)
if want_hm and got_hm != want_hm:
    print("FAIL got hm=%s want=%s" % (got_hm, want_hm), file=sys.stderr)
    sys.exit(1)
print("%s %s:%02x" % (got_date, got_hm, d[23]))
RTCREAD
}

rdef=$(rtc_check default none 2002-01-01 "" 2>>"$work/rtc.err" || true)
r05=$(rtc_check 2005 1117197868 2005-05-27 12:44 2>>"$work/rtc.err" || true)
r99=$(rtc_check 1999 929442030 1999-06-15 10:20 2>>"$work/rtc.err" || true)
if [ -n "$rdef" ] && [ -n "$r05" ] && [ -n "$r99" ]; then
	report PASS "the CMOS RTC matches clockStart" "default=$rdef; custom=$r05, $r99"
else
	report FAIL "the CMOS RTC matches clockStart" "def=[$rdef] 2005=[$r05] 1999=[$r99] $(tr '\n' ' ' < "$work/rtc.err" 2>/dev/null)"
fi

if [ -x "$run" ] && [ -f "$pkg" ]; then
	rj="$work/rtc/project"; rm -rf "$rj"; mkdir -p "$rj/files" "$rj/out"
	cp "$work/hdd/rtc.img" "$rj/files/boot.img"
	cp "$work/hdd/blank.img" "$rj/files/disk.img"
	if python3 "$here/tests/make-project.py" "$pkg" "$rj/p.chimeraProject" 2500 \
		--setting "machine=ga686bx - [Slot 1] Gigabyte GA-686BX" \
		--setting "cpu=Pentium II/450" --setting "fpu=builtin" \
		--setting "memSizeKB=16384" \
		--setting "videoCard=v3_3000 - 3DFX Voodoo 3 3000" \
		--setting "soundCard=none - None" \
		--setting "hddController=ide - [IDE] Standard IDE" \
		--setting "cdDrive=None" --setting "driveBType=None" \
		--setting "videoSpeed=Fast VLB/PCI" \
		--setting "clockStart=1117197868" \
		--file "floppy_a=$rj/files/boot.img" --file "hdd=$rj/files/disk.img" \
		--firmware "ga686bx_6BX.F2a=$roms/ga686bx/6BX.F2a" \
		--firmware "voodoo3_3000_3k12sd.rom=$roms/voodoo3_3000/3k12sd.rom" \
		--firmware "mda.rom=$roms/mda.rom" > "$rj/make.log" 2>&1 \
	   && "$run" --project "$rj/p.chimeraProject" "$pkg" --files "$rj/files" \
		--firmware "ga686bx_6BX.F2a=$roms/ga686bx/6BX.F2a" \
		--firmware "voodoo3_3000_3k12sd.rom=$roms/voodoo3_3000/3k12sd.rom" \
		--firmware "mda.rom=$roms/mda.rom" \
		--export-savedata "$rj/out" >> "$rj/run.log" 2>&1 \
	   && re=$(python3 - "$rj/out/disk.img" "2005-05-27" "12:44" <<'RTCENG'
import os, sys
img, want_date, want_hm = sys.argv[1:4]
if not os.path.exists(img): sys.exit(1)
d = open(img, "rb").read(1024)[512:]
if d[:16] != b"CHIMERA-PCEM-HD!": sys.exit(1)
got_date = "%02x%02x-%02x-%02x" % (d[16], d[17], d[18], d[19])
got_hm = "%02x:%02x" % (d[21], d[22])
if d[20] != 0 or d[25] != 0 or got_date != want_date or got_hm != want_hm: sys.exit(1)
print("%s %s:%02x" % (got_date, got_hm, d[23]))
RTCENG
	   ); then
		report PASS "clockStart through the engine" "chimera-run --project: $re"
	else
		report FAIL "clockStart through the engine" "see build/gate/rtc/project"
	fi
else
	report SKIP "clockStart through the engine" "no chimera-run"
fi

# ------------------------------------------------------- 5. savestates
if "$root/build/wbx/run-wbx" "$root/build/wbx/pcem.wbx" "$gw" 600 > /dev/null 2>&1; then
	report PASS "600-frame run for the state legs"
else
	report FAIL "600-frame run for the state legs"
fi

finish

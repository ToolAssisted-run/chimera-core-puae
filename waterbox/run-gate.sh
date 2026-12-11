#!/bin/sh
# The core's tests. Each line says what was compared. The script ends with a
# count of tests that passed, failed and were skipped, and with an error if
# any failed. A skipped test is not a pass.
#
#   waterbox/run-gate.sh
#
# CHIMERA_ROOT=<a Chimera checkout> adds the test that runs the package in
# Chimera's own headless runner (waterbox/build-package.sh -r <it> first).
# AMIGA_GAME=<folder> holds a game on one disk, an .adf file
# (tests/games-local/ninja when not given), AMIGA_GAME2=<folder> a game on two
# disks (tests/games-local/budokan), AMIGA_IPF_GAME=<folder> a game on one
# disk as an .ipf file (tests/games-local/pop: the tests' timings are
# Prince of Persia's), and AMIGA_KICKSTARTS=<folder> the Kickstart ROMs under
# the names the package gives them (tests/roms-local).
#
# Needs the native build (meson setup build/meson-native ... && ninja) and
# the sandboxed core (waterbox/setup-guest.sh && ninja -C build/meson-guest):
# docs/BUILDING.md.
#
# WHAT RUNS WITH NO FILES OF YOURS. No game and no Kickstart of Commodore's
# may be put in this repository or on a CI runner. PUAE carries AROS's free
# replacement Kickstart, and tests/make-amiga-disk.py writes a disk whose boot
# block is a small test program, so the "amiga:" tests run everywhere: the
# program runs, every control reaches it (both ports' joysticks, the mouse,
# the keyboard), its reads of the controls are seen, a write to the disk
# comes out as save data, a disk change reaches the drive, and the sandbox
# gives the native build's results with savestates. The "game:" tests need
# files of yours and say SKIP without them.
#
# The ways a test passes on a broken thing (Chimera's docs/gates.md) that
# these are written against: a machine that did nothing agrees with itself,
# so a run is first checked to have got somewhere; the end of a run hides a
# run that went another way and came back, so runs are compared as a stream
# of digests; and a comparison that cannot fail proves nothing, so each
# "the same" has a run beside it that must come out different.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
native="$root/build/meson-native/run-native"
runwbx="$root/build/meson-native/run-wbx"
core="$root/build/meson-guest/core.wbx"
chimera_root="${CHIMERA_ROOT:-}"
game="${AMIGA_GAME:-$root/tests/games-local/ninja}"
game2="${AMIGA_GAME2:-$root/tests/games-local/budokan}"
ipfgame="${AMIGA_IPF_GAME:-$root/tests/games-local/pop}"
kicks="${AMIGA_KICKSTARTS:-$root/tests/roms-local}"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
ok=0; failed=0; skipped=0
report() { # <test> <PASS|FAIL|SKIP> <what>
	printf '%-24s %-6s %s\n' "$1" "$2" "$3"
	case "$2" in PASS) ok=$((ok + 1)) ;; FAIL) failed=$((failed + 1)) ;; *) skipped=$((skipped + 1)) ;; esac
}
# check <test> <what> <condition...>
check() {
	ck_test="$1"; ck_what="$2"; shift 2
	if "$@"; then report "$ck_test" PASS "$ck_what"; else report "$ck_test" FAIL "$ck_what"; fi
}
stream() { grep '^frame' "$1"; }
same() { [ -s "$1" ] && [ -s "$2" ] && cmp -s "$1" "$2"; }
differ() { [ -s "$1" ] && [ -s "$2" ] && ! cmp -s "$1" "$2"; }
# field <file> <name>: the value after a name in the file's last report line
field() { stream "$1" | tail -1 | awk -v f="$2" '{for (i = 1; i <= NF; i++) if ($i == f) { print $(i + 1); exit }}'; }
# the program's numbers (tests/make-amiga-disk.py keeps them at 0x7E000 of
# Chip RAM, big-endian): half <dump> <offset> is a 16-bit one, in hex
half() { od -An -tx1 -j $((0x7E000 + $2)) -N2 "$1" 2> /dev/null | tr -d ' '; }
byte() { od -An -tx1 -j $((0x7E000 + $2)) -N1 "$1" 2> /dev/null | tr -d ' '; }
count() { printf '%d' "0x$(od -An -tx1 -j $((0x7E00C)) -N4 "$1" 2> /dev/null | tr -d ' ')"; }
# folder <name> <settings json> <disk>...: a work folder as the sandbox
# mounts a project - every file under its name
folder() {
	fd_dir="$work/$1"; fd_settings="$2"; shift 2
	mkdir -p "$fd_dir"
	fd_disks=""
	for fd_f in "$@"; do
		ln -sf "$fd_f" "$fd_dir/$(basename "$fd_f")"
		fd_disks="$fd_disks${fd_disks:+,}\"$(basename "$fd_f")\""
	done
	printf '{"disk":[%s]}' "$fd_disks" > "$fd_dir/slots"
	printf '%s' "$fd_settings" > "$fd_dir/settings"
}
nat() { nt_out="$1"; nt_dir="$2"; shift 2; "$native" "$work/$nt_dir" "$@" > "$work/$nt_out.out" 2> "$work/$nt_out.err"; }
box() { bx_out="$1"; bx_dir="$2"; shift 2; "$runwbx" "$core" "$work/$bx_dir" "$@" > "$work/$bx_out.out" 2> "$work/$bx_out.err"; }
# index <folder> <control>: the control's place in the panel
index() { "$native" "$work/$1" --frames 1 --list-panel 2> /dev/null | grep "'$2'" | awk '{print $2}'; }
# repeats <file> <first> <second> <count> <step>: do the report lines from
# frame <second> on repeat those from frame <first> on (run-wbx --rewind).
# The count of lag frames is the runner's own and goes on counting, so it is
# left out.
repeats() {
	awk -v a="$2" -v b="$3" -v n="$4" -v step="$5" '
		/^frame/ { f = $2; $1 = ""; $2 = ""; sub(/ lag [0-9]+$/, ""); line[f] = $0 }
		END {
			for (i = step; i < n; i += step) {
				if (!((a + i) in line) || !((b + i) in line) || line[a + i] != line[b + i]) exit 1
				seen++
			}
			exit seen > 0 ? 0 : 1
		}' "$1"
}

if [ ! -x "$native" ] || [ ! -x "$runwbx" ] || [ ! -f "$core" ]; then
	echo "not built: this needs build/meson-native/run-native and run-wbx, and build/meson-guest/core.wbx (docs/BUILDING.md)" >&2
	exit 1
fi

# ------------------------------------------------- the source and the package
# PUAE is the pinned commit with exactly the patches of patches/
patches="$(ls "$root"/patches/*.patch 2> /dev/null | wc -l)"
check "source:patched" "extern/libretro-uae is the pinned commit with the $patches patches of patches/" \
	sh -c "sh '$here/apply-patches.sh' > '$work/patches.log' 2>&1 && [ \"\$(git -C '$root' rev-parse HEAD:extern/libretro-uae)\" = \"\$(git -C '$root/extern/libretro-uae' rev-parse HEAD)\" ]"

# a sandbox build that failed must not be tested as the previous one
stale=""
for src in "$here"/cinterface.c "$here"/chimera-threads.c "$here"/ipf-reader.c "$root"/patches/*.patch; do
	[ -e "$src" ] || continue
	[ "$core" -nt "$src" ] || stale="$stale $(basename "$src")"
done
check "package:fresh" "core.wbx is not older than its sources${stale:+ (older than:$stale)}" [ -z "$stale" ]

# ------------------------------------------------- the Amiga, everywhere
mkdir -p "$work/disks"
python3 "$root/tests/make-amiga-disk.py" "$work/disks/prog.adf" > /dev/null
python3 "$root/tests/make-amiga-disk.py" "$work/disks/quiet.adf" nopad > /dev/null
python3 - "$work/disks/blank.adf" <<'PY'
import sys
open(sys.argv[1], "wb").write(bytes(901120))
PY
prog="$work/disks/prog.adf"
aros='{"kickstart":"aros"}'
folder pr "$aros" "$prog"
folder qu "$aros" "$work/disks/quiet.adf"

# the buttons and axes the package declares are the ones the core has, in order
"$native" "$work/pr" --frames 1 --list-panel > "$work/panel.out" 2> /dev/null
check "package:controls" "the package declares the core's own $(grep -c '^panel' "$work/panel.out") buttons and $(grep -c '^axis' "$work/panel.out") axes, in the core's order" \
	python3 - "$here/waterbox.config" "$work/panel.out" "$here/cinterface.c" <<'PY'
import json, re, sys
cfg = json.load(open(sys.argv[1]))
buttons, axes = [], 0
for line in open(sys.argv[2]):
    if line.startswith("panel "):
        buttons.append(line[line.index("'") + 1:line.rindex("'")])
    elif line.startswith("axis "):
        axes += 1
src = open(sys.argv[3]).read()
names = re.findall(r'"([^"]+)"', re.search(r"kAxisNames\[kAxes\] = \{([^}]*)\}", src).group(1))
m = cfg["machines"]
ok = [x["id"] for x in m] == ["AMIGA", "CD32", "CDTV"] and all(x["input"] == m[0]["input"] for x in m) and m[0]["input"]["buttons"] == buttons and [a["name"] for a in m[0]["input"]["axes"]] == names and len(names) == axes
sys.exit(0 if ok and len(buttons) == 119 and axes == 2 else 1)
PY
if [ -n "$chimera_root" ] && [ -f "$chimera_root/source/ui/qt/key_codes.inc" ]; then
	check "package:key-names" "every host key the package's default bindings name is a key Chimera knows: $(python3 "$root/tests/check-key-names.py" "$chimera_root" "$here/default_keybinds.json" 2>&1)" \
		sh -c "python3 '$root/tests/check-key-names.py' '$chimera_root' '$here/default_keybinds.json' > /dev/null 2>&1"
else
	report "package:key-names" SKIP "needs CHIMERA_ROOT, whose source names the keys Chimera knows"
fi

# AROS starts the boot block at about frame 630; the controls are held from
# frame 700 to the end, and the program's copy is read at frame 900
nat pr-idle pr --frames 900 --report 50 --dump-domain "Chip RAM" "$work/pr-idle.ram"
pictures="$(stream "$work/pr-idle.out" | awk '{print $7}' | sort -u | wc -l)"
check "amiga:runs" "a program this script writes on a disk boots with AROS's Kickstart: its frame count reached $(count "$work/pr-idle.ram") in 900 frames, with $pictures different pictures in 18 reports" \
	[ "$(count "$work/pr-idle.ram")" -gt 200 -a "$pictures" -gt 5 ]

held() { # held <name> <control>: the program run with one control held from 700
	nat "$1" pr --frames 900 --press "$(index pr "$2")":700:300 --dump-domain "Chip RAM" "$work/$1.ram"
}
held up "P1 Up"; held down "P1 Down"; held left "P1 Left"; held right "P1 Right"; held fire "P1 Fire"; held fire2 "P1 Fire 2"
# JOY1DAT's direction bits: left is bit 9, right bit 1, up bit 9 xor bit 8,
# down bit 1 xor bit 0 (the other bits are the port's counters)
dirs() { v=$((0x$(half "$1" 0))); echo "$(( (v >> 9 & 1) )) $(( (v >> 1 & 1) )) $(( (v >> 9 ^ v >> 8) & 1 )) $(( (v >> 1 ^ v) & 1 ))"; }
check "amiga:joystick" "P1's joystick in port 2: each direction held alone reads as that direction in JOY1DAT (left right up down: idle $(dirs "$work/pr-idle.ram"), up $(dirs "$work/up.ram"), down $(dirs "$work/down.ram"), left $(dirs "$work/left.ram"), right $(dirs "$work/right.ram")); Fire clears CIA-A's bit 7 ($(byte "$work/fire.ram" 4), idle $(byte "$work/pr-idle.ram" 4)) and Fire 2 POTGOR's bit 14 ($(half "$work/fire2.ram" 6), idle $(half "$work/pr-idle.ram" 6))" \
	sh -c "[ '$(dirs "$work/pr-idle.ram")' = '0 0 0 0' ] && [ '$(dirs "$work/up.ram")' = '0 0 1 0' ] && [ '$(dirs "$work/down.ram")' = '0 0 0 1' ] && [ '$(dirs "$work/left.ram")' = '1 0 1 0' -o '$(dirs "$work/left.ram")' = '1 0 0 0' ] && [ '$(dirs "$work/right.ram")' = '0 1 0 0' -o '$(dirs "$work/right.ram")' = '0 1 0 1' ] && [ '$(byte "$work/fire.ram" 4)' = 7c ] && [ '$(byte "$work/pr-idle.ram" 4)' = fc ] && [ '$(half "$work/fire2.ram" 6)' = 1500 ] && [ '$(half "$work/pr-idle.ram" 6)' = 5500 ]"

held mleft "Mouse Left"; held mright "Mouse Right"
nat mmove pr --frames 900 --axis 0:5:700:10 --axis 1:-3:700:10 --dump-domain "Chip RAM" "$work/mmove.ram"
check "amiga:mouse" "the mouse in port 1: moved 5 right and 3 up for 10 frames, JOY0DAT's counters read $(half "$work/mmove.ram" 2) (50 across, -30 down: e232); Mouse Left clears CIA-A's bit 6 ($(byte "$work/mleft.ram" 4)) and Mouse Right POTGOR's bit 10 ($(half "$work/mright.ram" 6))" \
	sh -c "[ '$(half "$work/mmove.ram" 2)' = e232 ] && [ '$(half "$work/pr-idle.ram" 2)' = 0000 ] && [ '$(byte "$work/mleft.ram" 4)' = bc ] && [ '$(half "$work/mright.ram" 6)' = 5100 ]"

held keyA "Key A"
nat keytap pr --frames 900 --press "$(index pr "Key A")":700:10 --dump-domain "Chip RAM" "$work/keytap.ram"
check "amiga:keyboard" "a key reaches the program as the keyboard sends it: A held, its code 20 once ($(byte "$work/keyA.ram" 8), $(printf '%d' "0x$(half "$work/keyA.ram" 10)") key); A pressed and let go, 20 then a0 ($(byte "$work/keytap.ram" 8), $(printf '%d' "0x$(half "$work/keytap.ram" 10)") keys)" \
	sh -c "[ '$(byte "$work/keyA.ram" 8)' = 20 ] && [ '$(half "$work/keyA.ram" 10)' = 0001 ] && [ '$(byte "$work/keytap.ram" 8)' = a0 ] && [ '$(half "$work/keytap.ram" 10)' = 0002 ]"

folder p1 '{"kickstart":"aros","port1":"joystick"}' "$prog"
nat p1up p1 --frames 900 --press "$(index p1 "P2 Up")":700:300 --dump-domain "Chip RAM" "$work/p1up.ram"
nat p1fire p1 --frames 900 --press "$(index p1 "P2 Fire")":700:300 --dump-domain "Chip RAM" "$work/p1fire.ram"
check "amiga:port1-joystick" "with Port 1 set to a joystick, P2's controls reach port 1: Up in JOY0DAT ($(half "$work/p1up.ram" 2)), Fire as CIA-A's bit 6 ($(byte "$work/p1fire.ram" 4))" \
	sh -c "[ '$(half "$work/p1up.ram" 2)' = 0100 ] && [ '$(byte "$work/p1fire.ram" 4)' = bc ]"

folder none '{"kickstart":"aros","port1":"none","port2":"cd32pad"}' "$prog"
"$native" "$work/none" --frames 1 --list-panel > "$work/none-panel.out" 2> /dev/null
check "amiga:controls" "which controls are live follows the ports: $(grep -c ' active$' "$work/panel.out") with a mouse and a joystick, $(grep -c ' active$' "$work/none-panel.out") with nothing in port 1 and the CD32's pad in port 2 (its five more buttons, no mouse)" \
	sh -c "grep -q \"'P1 Play' active\" '$work/none-panel.out' && ! grep -q \"'Mouse Left' active\" '$work/none-panel.out' && grep -q \"'Mouse Left' active\" '$work/panel.out' && ! grep -q \"'P1 Play' active\" '$work/panel.out'"

# the CD32's pad in port 2, read as games read it, one bit a clock of the
# fire line (the cd32pad program writes the seven buttons to 0x7E010)
python3 "$root/tests/make-amiga-disk.py" "$work/disks/pad.adf" cd32pad > /dev/null
folder pad '{"kickstart":"aros","port1":"none","port2":"cd32pad"}' "$work/disks/pad.adf"
nat pad-idle pad --frames 900 --dump-domain "Chip RAM" "$work/pad-idle.ram"
padbits=""
for b in "P1 Fire" "P1 Fire 2" "P1 Play" "P1 Rewind" "P1 Forward" "P1 Green" "P1 Yellow"; do
	n="pad-$(echo "$b" | tr -d ' ')"
	nat "$n" pad --frames 900 --press "$(index pad "$b")":700:300 --dump-domain "Chip RAM" "$work/$n.ram"
	padbits="$padbits $(byte "$work/$n.ram" 17)"
done
check "amiga:cd32-pad" "the CD32's pad in port 2: each button held alone is its own bit of what the pad shifts out (Fire, Fire 2, Play, Rewind, Forward, Green, Yellow:$padbits; red 40, blue 80, play 02, rewind 04, forward 08, green 10, yellow 20), none held $(byte "$work/pad-idle.ram" 17)" \
	[ "$padbits" = " 40 80 02 04 08 10 20" -a "$(byte "$work/pad-idle.ram" 17)" = 00 ]

# every kind of control in one run, native and sandbox
keysrun="--frames 900 --report 25 --press $(index pr "P1 Up"):700:20 --press $(index pr "P1 Fire"):720:10 --press $(index pr "Mouse Left"):740:10 --press $(index pr "Key Space"):800:5 --press $(index pr "P1 Fire 2"):820:30"
allrun="$keysrun --axis 0:7:760:20 --axis 1:2:770:20"
nat all pr $allrun
box all-box pr $allrun
box keys-box pr $keysrun
for n in all all-box keys-box pr-idle; do stream "$work/$n.out" > "$work/$n.stream"; done
check "amiga:sandbox" "native and sandbox print the same $(wc -l < "$work/all.stream") digests of memory, picture and sound, with every kind of control used and the mouse moved" \
	same "$work/all.stream" "$work/all-box.stream"
check "amiga:controls-change-the-run" "the run with the controls used differs from the idle one, and moving the mouse changes it again" \
	sh -c "! cmp -s '$work/keys-box.stream' '$work/pr-idle.stream' && ! cmp -s '$work/all-box.stream' '$work/keys-box.stream'"

# the sound: 44.1 kHz at 50 frames a second is 882 pairs a frame. AROS
# writes VPOSW once as it starts (one frame of 569 lines, about frame 413,
# with that much more sound); from then on every frame has 882 again
# (patch 0005; before it, 486 for good)
nat snd pr --frames 900 --report 1
check "amiga:sound-rate" "after AROS has started, each of frames 420 to 900 hands out 882 pairs of samples ($(stream "$work/snd.out" | awk '$2 >= 420 && $9 != 882' | wc -l) did not)" \
	sh -c "[ \$(grep '^frame' '$work/snd.out' | awk '\$2 >= 420' | wc -l) = 481 ] && [ \$(grep '^frame' '$work/snd.out' | awk '\$2 >= 420 && \$9 != 882' | wc -l) = 0 ]"

# lag: the program reads its controls every frame, its twin never does;
# both count lag frames while AROS boots
nat q qu --frames 900 --report 100
lag700() { stream "$1" | awk '$2 == 700 {print $NF}'; }
check "amiga:lag" "from frame 700 to 900 the program that reads its controls has no lag frame ($(lag700 "$work/pr-idle.out") then $(field "$work/pr-idle.out" lag)) and its twin that reads none has 200 ($(lag700 "$work/q.out") then $(field "$work/q.out" lag))" \
	[ "$(field "$work/pr-idle.out" lag)" = "$(lag700 "$work/pr-idle.out")" -a $(( $(field "$work/q.out" lag) - $(lag700 "$work/q.out") )) = 200 ]

box all-rerecord pr $allrun --rerecord
box all-session pr $allrun --session
box rewind pr --frames 1600 --report 5 --press "$(index pr "P1 Up")":700:900 --rewind
stream "$work/all-rerecord.out" > "$work/all-rerecord.stream"
stream "$work/all-session.out" > "$work/all-session.stream"
check "amiga:state-every-frame" "a state saved and loaded every frame changes nothing" same "$work/all-box.stream" "$work/all-rerecord.stream"
check "amiga:state-other-box" "a state moved to a new sandbox half way changes nothing" same "$work/all-box.stream" "$work/all-session.stream"
check "amiga:state-rewind" "a state kept at frame 800 and loaded at 1200: the frames after the load repeat those after the save" \
	repeats "$work/rewind.out" 800 1200 400 5

# the disk: the program writes its first 512 bytes to sector 1700; the disk
# comes out changed as save data, the user's file stays as it was
mkdir -p "$work/saved"
box save pr --frames 700 --savedata-out "$work/saved"
check "amiga:disk-write" "the program's write reaches the disk: Export Save Data gives prog.adf, which differs from the file only in sector 1700, where the boot block's first 512 bytes are; the file itself is unchanged" \
	python3 - "$prog" "$work/saved/prog.adf" "$work/disks/prog.adf" <<'PY'
import sys
orig = open(sys.argv[1], "rb").read()
try:
    out = open(sys.argv[2], "rb").read()
except OSError:
    sys.exit(1)
diff = [i for i in range(len(orig)) if orig[i] != out[i]] if len(out) == len(orig) else [0]
ok = diff and min(diff) >= 1700 * 512 and max(diff) < 1701 * 512 and out[1700 * 512:1701 * 512] == orig[:512]
sys.exit(0 if ok else 1)
PY

# a disk change: a blank disk in the drive, the program the second disk
folder ch "$aros" "$work/disks/blank.adf" "$prog"
nat ch-stay ch --frames 1500 --dump-domain "Chip RAM" "$work/ch-stay.ram"
nat ch-swap ch --frames 1500 --press "$(index ch "Next Disk")":100:5 --press "$(index ch "Eject Disk")":120:10 --dump-domain "Chip RAM" "$work/ch-swap.ram"
check "amiga:disk-change" "with a blank disk in the drive nothing boots (the program's count: $(count "$work/ch-stay.ram")); Next Disk and Eject Disk put the program's disk in and it runs ($(count "$work/ch-swap.ram") frames by frame 1500)" \
	[ "$(count "$work/ch-swap.ram")" -gt 100 -a "$(count "$work/ch-swap.ram")" -lt 1500 -a \( "$(count "$work/ch-stay.ram")" = 0 -o "$(count "$work/ch-stay.ram")" -gt 4000000000 \) ]

# ------------------------------------------------- IPF disks
# An .ipf disk is read by the core's own reader (waterbox/ipf-reader.c, MAME's
# in C), not by the SPS library upstream loads. tests/make-ipf.py writes IPF
# images of the program's disk. The reader alone (ipf-check, driven as the
# drive drives it) hands over every cell as written, weak bits that come out
# different on the next revolution, Copylock's cell lengths, and noise for
# the tracks the image does not have; a second run hands over the same. In
# the Amiga the program boots from the IPF and reads the controls as it does
# from the .adf, and the sandbox gives the native build's digests, with a
# state saved and loaded every frame too.
python3 "$root/tests/make-ipf.py" "$prog" "$work/disks/check.ipf" weak=3:2:32 copylock=5 expect="$work/disks/check.expect"
"$root/build/meson-native/ipf-check" "$work/disks/check.ipf" "$work/disks/check.expect" > "$work/ipf-check1.out" 2>&1
ic=$?
"$root/build/meson-native/ipf-check" "$work/disks/check.ipf" "$work/disks/check.expect" > "$work/ipf-check2.out" 2>&1
check "ipf:reader" "the reader alone, on an IPF of the program's disk with weak bits on track 3 and Copylock's cell lengths on track 5: $(head -c 300 "$work/ipf-check1.out"); a second run hands over the same" \
	sh -c "[ $ic = 0 ] && cmp -s '$work/ipf-check1.out' '$work/ipf-check2.out'"

python3 "$root/tests/make-ipf.py" "$prog" "$work/disks/prog.ipf"
folder pi "$aros" "$work/disks/prog.ipf"
ipfrun="--frames 900 --report 25 --press $(index pr "P1 Up"):700:300 --press $(index pr "Key A"):720:5"
nat ipf-adf pr $ipfrun --dump-domain "Chip RAM" "$work/ipf-adf.ram"
nat ipf pi $ipfrun --dump-domain "Chip RAM" "$work/ipf.ram"
box ipf-box pi $ipfrun
box ipf-rerecord pi $ipfrun --rerecord
for n in ipf ipf-adf ipf-box ipf-rerecord; do stream "$work/$n.out" > "$work/$n.stream"; done
check "amiga:ipf" "the program boots from an IPF of its disk ($(count "$work/ipf.ram") frames counted, $(count "$work/ipf-adf.ram") from the .adf) and reads Up and a key as from the .adf (JOY1DAT $(half "$work/ipf.ram" 0) and $(half "$work/ipf-adf.ram" 0), last key $(byte "$work/ipf.ram" 8) and $(byte "$work/ipf-adf.ram" 8)); native and sandbox print the same $(wc -l < "$work/ipf.stream") digests, and a state saved and loaded every frame changes nothing" \
	sh -c "[ $(count "$work/ipf.ram") -gt 200 ] && [ '$(half "$work/ipf.ram" 0)' = '$(half "$work/ipf-adf.ram" 0)' ] && [ '$(half "$work/ipf.ram" 0)' != '$(half "$work/pr-idle.ram" 0)' ] && [ '$(byte "$work/ipf.ram" 8)' = a0 ] && [ '$(half "$work/ipf.ram" 10)' = '$(half "$work/ipf-adf.ram" 10)' ] && cmp -s '$work/ipf.stream' '$work/ipf-box.stream' && cmp -s '$work/ipf-box.stream' '$work/ipf-rerecord.stream'"

# ------------------------------------------------- what is refused
mkdir -p "$work/nodisk"
printf '{"disk":[]}' > "$work/nodisk/slots"; printf '{}' > "$work/nodisk/settings"
nat nodisk nodisk --frames 1
check "refused:no-disk" "an Amiga with no disk is refused, and says so" grep -q "Init failed.*error.no_disk" "$work/nodisk.out" "$work/nodisk.err"
folder nokick '{"model":"A1200"}' "$prog"
nat nokick nokick --frames 1
check "refused:kickstart-missing" "an A1200 with no Kickstart ROM is refused, by the ROM's name" \
	grep -q "Init failed.*amiga-os-310-a1200.rom" "$work/nokick.out" "$work/nokick.err"

# ------------------------------------------------- Chimera's engine
runner="$chimera_root/build/dll/chimera-run"
package="$chimera_root/build/Cores/puae.chimeraCore"
if [ -n "$chimera_root" ] && [ -x "$runner" ] && [ -f "$package" ]; then
	mkdir -p "$work/proj"
	cp "$prog" "$work/proj/"
	python3 "$root/tests/make-project.py" "$package" "$work/proj/prog.chimeraProject" 900 kickstart=aros \
		"press=P1 Up:699:20" "press=Key Space:719:5" panel="$work/panel.out" -- disk="$work/proj/prog.adf" > /dev/null
	"$runner" --project "$work/proj/prog.chimeraProject" "$package" --files "$work/proj" --frames 900 \
		--dump "Chip RAM=$work/engine.ram" > "$work/engine.log" 2>&1
	box eng pr --frames 900 --press "$(index pr "P1 Up")":700:20 --press "$(index pr "Key Space")":720:5 --dump-domain "Chip RAM" "$work/eng.ram"
	check "engine:amiga" "a project of the program with presses plays in Chimera's headless runner to the sandbox runner's Chip RAM ($(wc -c < "$work/eng.ram" 2> /dev/null) bytes, the program's count $(count "$work/engine.ram")), another than the idle run's" \
		sh -c "cmp -s '$work/engine.ram' '$work/eng.ram' && ! cmp -s '$work/engine.ram' '$work/pr-idle.ram'"
	# a Turbo seek runs frames without drawing them and stores states on the
	# way: each must be the same bytes as a state stored after the same frames
	# drawn (the picture handed out and the drawing switch are in no state)
	"$runner" --project "$work/proj/prog.chimeraProject" "$package" --files "$work/proj" \
		--check-turbo-states 300,600,900 > "$work/turbo.log" 2>&1
	turbo_rc=$?
	check "engine:turbo-states" "states stored at frames 300, 600 and 900 of the program's project are the same bytes drawn or not: $(sed -n 's/^turbo-states frame \([0-9]*\): \(the same\|differs\).*/\1 \2/p' "$work/turbo.log" | paste -sd, -)$(sed -n 's/^turbo-states   [^ ]*/;/p' "$work/turbo.log" | sort -u | paste -sd' ' -)" \
		sh -c "[ $turbo_rc = 0 ] && [ \$(grep -c ': the same' '$work/turbo.log') = 3 ]"
else
	for t in engine:amiga engine:turbo-states; do
		report "$t" SKIP "needs CHIMERA_ROOT with build/dll/chimera-run and build/Cores/puae.chimeraCore"
	done
fi

# ------------------------------------------------- games
adf="$(ls "$game"/*.adf 2> /dev/null | head -1)"
if [ -n "$adf" ] && [ -f "$kicks/amiga-os-130.rom" ]; then
	folder gm '{}' "$adf"; ln -sf "$kicks/amiga-os-130.rom" "$work/gm/amiga-os-130.rom"
	# the mouse moved while the Amiga's own system reads it (patch 0007)
	gmrun="--frames 2600 --report 50 --press $(index gm "P1 Fire"):1600:30 --press $(index gm "Mouse Left"):1700:10 --press $(index gm "Key Space"):1800:5 --axis 0:4:1900:20 --axis 1:-3:1950:40"
	nat gm-idle gm --frames 2600 --report 50
	nat gm gm $gmrun
	box gm-box gm $gmrun
	box gm-rerecord gm $gmrun --rerecord
	box gm-session gm $gmrun --session
	for n in gm gm-idle gm-box gm-rerecord gm-session; do stream "$work/$n.out" > "$work/$n.stream"; done
	pictures="$(awk '{print $7}' "$work/gm.stream" | sort -u | wc -l)"
	check "game:runs" "$(basename "$adf") boots on Kickstart 1.3 (an A500): $pictures different pictures in 52 reports, and the controls change the run" \
		sh -c "[ $pictures -gt 3 ] && ! cmp -s '$work/gm.stream' '$work/gm-idle.stream'"
	check "game:sandbox" "native and sandbox print the same $(wc -l < "$work/gm.stream") digests with presses and the mouse moved" same "$work/gm.stream" "$work/gm-box.stream"
	check "game:states" "a state saved and loaded every frame, and a state moved to a new sandbox, change nothing" \
		sh -c "cmp -s '$work/gm-box.stream' '$work/gm-rerecord.stream' && cmp -s '$work/gm-box.stream' '$work/gm-session.stream'"
	if [ -f "$kicks/amiga-os-310-a1200.rom" ]; then
		folder a12 '{"model":"A1200"}' "$adf"; ln -sf "$kicks/amiga-os-310-a1200.rom" "$work/a12/amiga-os-310-a1200.rom"
		nat a12 a12 --frames 1500 --report 50
		box a12-box a12 --frames 1500 --report 50
		for n in a12 a12-box; do stream "$work/$n.out" > "$work/$n.stream"; done
		folder a12c '{"model":"A1200","initialTime":"1262304000"}' "$adf"; ln -sf "$kicks/amiga-os-310-a1200.rom" "$work/a12c/amiga-os-310-a1200.rom"
		nat a12c a12c --frames 1500 --report 50
		stream "$work/a12c.out" > "$work/a12c.stream"
		check "game:clock" "Kickstart 3.1 reads the A1200's clock: with the Starting Clock on the first of January 2010 the run is another one than with the default" \
			differ "$work/a12c.stream" "$work/a12.stream"
		check "game:a1200" "on an A1200 with Kickstart 3.1 the disk boots ($(awk '{print $7}' "$work/a12.stream" | sort -u | wc -l) different pictures), another run than the A500's, and the sandbox gives the native build's digests" \
			sh -c "[ \$(awk '{print \$7}' '$work/a12.stream' | sort -u | wc -l) -gt 2 ] && cmp -s '$work/a12.stream' '$work/a12-box.stream' && ! cmp -s '$work/a12.stream' '$work/gm-idle.stream'"
	else
		report "game:a1200" SKIP "no Kickstart 3.1 for the A1200 (amiga-os-310-a1200.rom in AMIGA_KICKSTARTS)"
		report "game:clock" SKIP "no Kickstart 3.1 for the A1200 (amiga-os-310-a1200.rom in AMIGA_KICKSTARTS)"
	fi
else
	for t in game:runs game:sandbox game:states game:a1200 game:clock; do
		report "$t" SKIP "no game (AMIGA_GAME) or no Kickstart 1.3 (amiga-os-130.rom in AMIGA_KICKSTARTS)"
	done
fi
d1="$(ls "$game2"/*.adf 2> /dev/null | sort | sed -n 1p)"
d2="$(ls "$game2"/*.adf 2> /dev/null | sort | sed -n 2p)"
if [ -n "$d2" ] && [ -f "$kicks/amiga-os-130.rom" ]; then
	folder g2 '{}' "$d2" "$d1"; ln -sf "$kicks/amiga-os-130.rom" "$work/g2/amiga-os-130.rom"
	nat g2-stay g2 --frames 2000 --report 50
	nat g2-swap g2 --frames 2000 --report 50 --press "$(index g2 "Next Disk")":600:5 --press "$(index g2 "Eject Disk")":620:10
	box g2-swap-box g2 --frames 2000 --report 50 --press "$(index g2 "Next Disk")":600:5 --press "$(index g2 "Eject Disk")":620:10
	for n in g2-stay g2-swap g2-swap-box; do stream "$work/$n.out" > "$work/$n.stream"; done
	check "game:disk-change" "a game's second disk in the drive: changed to its first, the run leaves the one that stays ($(awk '{print $7}' "$work/g2-swap.stream" | sort -u | wc -l) pictures against $(awk '{print $7}' "$work/g2-stay.stream" | sort -u | wc -l)), and the sandbox gives the native build's digests" \
		sh -c "! cmp -s '$work/g2-swap.stream' '$work/g2-stay.stream' && cmp -s '$work/g2-swap.stream' '$work/g2-swap-box.stream' && [ \$(awk '{print \$7}' '$work/g2-swap.stream' | sort -u | wc -l) -gt \$(awk '{print \$7}' '$work/g2-stay.stream' | sort -u | wc -l) ]"
else
	report "game:disk-change" SKIP "no game on two disks (AMIGA_GAME2) or no Kickstart 1.3"
fi

ipf="$(ls "$ipfgame"/*.ipf 2> /dev/null | head -1)"
if [ -n "$ipf" ] && [ -f "$kicks/amiga-os-130.rom" ]; then
	folder gi '{}' "$ipf"; ln -sf "$kicks/amiga-os-130.rom" "$work/gi/amiga-os-130.rom"
	# Prince of Persia: its title by frame 1900, Fire and Space into the game
	girun="--frames 4000 --report 50 --press $(index gi "P1 Fire"):2950:20 --press $(index gi "Key Space"):3100:5"
	nat gi-idle gi --frames 4000 --report 50
	nat gi gi $girun
	box gi-box gi $girun
	box gi-rerecord gi $girun --rerecord
	for n in gi gi-idle gi-box gi-rerecord; do stream "$work/$n.out" > "$work/$n.stream"; done
	check "game:ipf" "$(basename "$ipf") boots from its IPF on Kickstart 1.3 ($(awk '{print $7}' "$work/gi.stream" | sort -u | wc -l) different pictures in $(wc -l < "$work/gi.stream") reports), the controls change the run, the sandbox gives the native build's digests, and a state saved and loaded every frame changes nothing" \
		sh -c "[ \$(awk '{print \$7}' '$work/gi.stream' | sort -u | wc -l) -gt 10 ] && ! cmp -s '$work/gi.stream' '$work/gi-idle.stream' && cmp -s '$work/gi.stream' '$work/gi-box.stream' && cmp -s '$work/gi-box.stream' '$work/gi-rerecord.stream'"
else
	report "game:ipf" SKIP "no game as an .ipf (AMIGA_IPF_GAME) or no Kickstart 1.3"
fi

# ------------------------------------------------- the CD32
# A disc instead of floppy disks: a CD this script writes (an audio track of
# a tone), which the CD32's start-up screen shows in its CD player and plays
# when red is pressed, and a game's CD (AMIGA_CD32_GAME, a .cue with its
# tracks; tests/games-local/worms when not given). The drive and CD audio
# run on UAE's threads, which the core runs one at a time (patch 0008): the
# sandbox must give the native build's digests, with states too.
cd32game="${AMIGA_CD32_GAME:-$root/tests/games-local/worms}"
cdfolder() { # cdfolder <name> <settings> <cue folder> <cue>: a CD32 work folder
	mkdir -p "$work/$1"
	for f in "$3"/*; do ln -sf "$f" "$work/$1/$(basename "$f")"; done
	for f in amiga-os-310-cd32.rom amiga-os-310-cd32-ext.rom; do ln -sf "$kicks/$f" "$work/$1/$f"; done
	printf '{"disc":["%s"]}' "$4" > "$work/$1/slots"
	printf '%s' "$2" > "$work/$1/settings"
}
if [ -f "$kicks/amiga-os-310-cd32.rom" ] && [ -f "$kicks/amiga-os-310-cd32-ext.rom" ]; then
	mkdir -p "$work/tonecd"
	python3 "$root/tests/make-audio-cd.py" "$work/tonecd" > /dev/null
	cdfolder acd '{"model":"CD32"}' "$work/tonecd" tone.cue
	red="$(index acd "P1 Fire")"
	acdrun="--frames 2400 --report 20 --press $red:800:5"
	nat acd-idle acd --frames 2400 --report 20
	nat acd acd $acdrun
	box acd-box acd $acdrun
	box acd-rerecord acd $acdrun --rerecord
	box acd-session acd $acdrun --session
	box acd-rewind acd --frames 2400 --report 5 --press "$red":800:5 --rewind
	for n in acd acd-idle acd-box acd-rerecord acd-session; do stream "$work/$n.out" > "$work/$n.stream"; done
	sounds() { awk -v a="$2" -v b="$3" '$2 > a && $2 <= b {print $10}' "$1" | sort -u | wc -l; }
	check "cd32:audio-cd" "the CD32 starts with an audio CD in its CD player ($(awk '{print $7}' "$work/acd.stream" | sort -u | wc -l) pictures); red plays the track: $(sounds "$work/acd.stream" 0 780) sound before it and $(sounds "$work/acd.stream" 900 2400) different sounds in the 75 reports after, where the run without it keeps $(sounds "$work/acd-idle.stream" 900 2400)" \
		[ "$(sounds "$work/acd.stream" 0 780)" = 1 -a "$(sounds "$work/acd.stream" 900 2400)" -gt 30 -a "$(sounds "$work/acd-idle.stream" 900 2400)" = 1 ]
	check "cd32:sandbox" "native and sandbox print the same $(wc -l < "$work/acd.stream") digests while the drive and CD audio run" same "$work/acd.stream" "$work/acd-box.stream"
	check "cd32:states" "while the CD plays, a state saved and loaded every frame, and a state moved to a new sandbox, change nothing" \
		sh -c "cmp -s '$work/acd-box.stream' '$work/acd-rerecord.stream' && cmp -s '$work/acd-box.stream' '$work/acd-session.stream'"
	check "cd32:state-rewind" "a state kept at frame 1200, while the CD plays, and loaded at 1800: the frames after the load repeat those after the save" \
		repeats "$work/acd-rewind.out" 1200 1800 600 5

	# the save memory: the CD32 writes its header into empty save memory as
	# it starts, which Export Save Data gives out; that file with bytes of
	# this script's in it is read in and comes back the same; a file of
	# another size is refused
	mkdir -p "$work/nv0-out" "$work/nv-out"
	box nv0 acd --frames 300 --savedata-out "$work/nv0-out"
	python3 - "$work/nv0-out/cd32.nvr" "$work/tonecd/mark.nvr" "$work/tonecd/short.nvr" <<'PY'
import sys
try:
    b = bytearray(open(sys.argv[1], "rb").read())
except OSError:
    b = bytearray(1024)
b[0x100:0x110] = b"CHIMERA-NVR-TEST"
open(sys.argv[2], "wb").write(b)
open(sys.argv[3], "wb").write(bytes(512))
PY
	cdfolder nv '{"model":"CD32"}' "$work/tonecd" tone.cue
	printf '{"disc":["tone.cue"],"savedata":["mark.nvr"]}' > "$work/nv/slots"
	box nv nv --frames 300 --savedata-out "$work/nv-out"
	cdfolder nvbad '{"model":"CD32"}' "$work/tonecd" tone.cue
	printf '{"disc":["tone.cue"],"savedata":["short.nvr"]}' > "$work/nvbad/slots"
	nat nvbad nvbad --frames 1
	check "cd32:save-memory" "the CD32's save memory: started empty, the CD32 writes its header ($(od -An -tx1 -N3 "$work/nv0-out/cd32.nvr" 2> /dev/null | tr -d ' ')) and Export Save Data gives it as cd32.nvr; that file with 16 bytes of this script's at 0x100 is read in and comes back the same; a file of 512 bytes is refused" \
		sh -c "[ \"\$(od -An -tx1 -N3 '$work/nv0-out/cd32.nvr' | tr -d ' ')\" = 0056a9 ] && cmp -s '$work/tonecd/mark.nvr' '$work/nv-out/cd32.nvr' && grep -q 'Init failed.*error.save_size.short.nvr' '$work/nvbad.out' '$work/nvbad.err'"

	cue="$(ls "$cd32game"/*.cue 2> /dev/null | head -1)"
	if [ -n "$cue" ]; then
		cdfolder cg '{"model":"CD32"}' "$cd32game" "$(basename "$cue")"
		cgrun="--frames 4000 --report 50 --press $(index cg "P1 Fire"):3000:5 --press $(index cg "P1 Right"):3200:30"
		nat cg cg $cgrun
		box cg-box cg $cgrun
		box cg-rerecord cg --frames 1500 --report 50 --rerecord
		nat cg-short cg --frames 1500 --report 50
		for n in cg cg-box cg-rerecord cg-short; do stream "$work/$n.out" > "$work/$n.stream"; done
		check "cd32:game" "$(basename "$cue") boots from its CD ($(awk '{print $7}' "$work/cg.stream" | sort -u | wc -l) different pictures in 80 reports), and the sandbox gives the native build's digests, with presses" \
			sh -c "[ \$(awk '{print \$7}' '$work/cg.stream' | sort -u | wc -l) -gt 20 ] && cmp -s '$work/cg.stream' '$work/cg-box.stream'"
		check "cd32:game-states" "while the game loads from its CD, a state saved and loaded every frame changes nothing (1,500 frames)" same "$work/cg-short.stream" "$work/cg-rerecord.stream"
	else
		for t in cd32:game cd32:game-states; do report "$t" SKIP "no CD32 game (a .cue in AMIGA_CD32_GAME)"; done
	fi
else
	for t in cd32:audio-cd cd32:sandbox cd32:states cd32:state-rewind cd32:save-memory cd32:game cd32:game-states; do
		report "$t" SKIP "no CD32 Kickstart and extended ROM (amiga-os-310-cd32.rom, amiga-os-310-cd32-ext.rom in AMIGA_KICKSTARTS)"
	done
fi
# ------------------------------------------------- the CDTV
# Kickstart 1.3 with the CDTV's extended ROM: the same audio CD, which the
# CDTV's start-up shows in its CD player and plays on the joystick's fire
if [ -f "$kicks/amiga-os-130.rom" ] && [ -f "$kicks/amiga-os-130-cdtv-ext.rom" ]; then
	mkdir -p "$work/tonecd"
	[ -f "$work/tonecd/tone.cue" ] || python3 "$root/tests/make-audio-cd.py" "$work/tonecd" > /dev/null
	tvfolder() { # tvfolder <name> <settings>: a CDTV work folder with the audio CD
		mkdir -p "$work/$1"
		for f in tone.cue tone.bin; do ln -sf "$work/tonecd/$f" "$work/$1/$f"; done
		for f in amiga-os-130.rom amiga-os-130-cdtv-ext.rom; do ln -sf "$kicks/$f" "$work/$1/$f"; done
		printf '{"disc":["tone.cue"]}' > "$work/$1/slots"
		printf '%s' "$2" > "$work/$1/settings"
	}
	tvfolder tv '{"model":"CDTV"}'
	fire="$(index tv "P1 Fire")"
	tvrun="--frames 2400 --report 20 --press $fire:800:5"
	nat tv-idle tv --frames 2400 --report 20
	nat tv tv $tvrun
	box tv-box tv $tvrun
	box tv-rerecord tv $tvrun --rerecord
	box tv-session tv $tvrun --session
	for n in tv tv-idle tv-box tv-rerecord tv-session; do stream "$work/$n.out" > "$work/$n.stream"; done
	tvsounds() { awk -v a="$2" -v b="$3" '$2 > a && $2 <= b {print $10}' "$1" | sort -u | wc -l; }
	check "cdtv:audio-cd" "the CDTV starts with an audio CD in its CD player ($(awk '{print $7}' "$work/tv.stream" | sort -u | wc -l) pictures); the joystick's fire plays the track: $(tvsounds "$work/tv.stream" 0 780) sound before it and $(tvsounds "$work/tv.stream" 900 2400) different sounds in the 75 reports after, where the run without it keeps $(tvsounds "$work/tv-idle.stream" 900 2400)" \
		[ "$(tvsounds "$work/tv.stream" 0 780)" = 1 -a "$(tvsounds "$work/tv.stream" 900 2400)" -gt 30 -a "$(tvsounds "$work/tv-idle.stream" 900 2400)" = 1 ]
	check "cdtv:sandbox" "native and sandbox print the same $(wc -l < "$work/tv.stream") digests, and a state saved and loaded every frame, and one moved to a new sandbox, change nothing" \
		sh -c "cmp -s '$work/tv.stream' '$work/tv-box.stream' && cmp -s '$work/tv-box.stream' '$work/tv-rerecord.stream' && cmp -s '$work/tv-box.stream' '$work/tv-session.stream'"

	# the save memory, as the CD32's: the CDTV writes its header, the file
	# with this script's bytes in it comes back the same
	mkdir -p "$work/tv0-out" "$work/tvnv-out"
	box tv0 tv --frames 1500 --savedata-out "$work/tv0-out"
	python3 - "$work/tv0-out/cdtv.nvr" "$work/tonecd/tvmark.nvr" <<'PY'
import sys
try:
    b = bytearray(open(sys.argv[1], "rb").read())
except OSError:
    b = bytearray(32768)
b[0x1000:0x1010] = b"CHIMERA-NVR-TEST"
open(sys.argv[2], "wb").write(b)
PY
	tvfolder tvnv '{"model":"CDTV"}'
	ln -sf "$work/tonecd/tvmark.nvr" "$work/tvnv/tvmark.nvr"
	printf '{"disc":["tone.cue"],"savedata":["tvmark.nvr"]}' > "$work/tvnv/slots"
	box tvnv tvnv --frames 300 --savedata-out "$work/tvnv-out"
	check "cdtv:save-memory" "the CDTV's save memory: started empty, the CDTV writes its header ($(od -An -c -N2 "$work/tv0-out/cdtv.nvr" 2> /dev/null | tr -d ' ')) and Export Save Data gives it as cdtv.nvr (32 KB); that file with 16 bytes of this script's at 0x1000 is read in and comes back the same" \
		sh -c "[ \"\$(od -An -c -N2 '$work/tv0-out/cdtv.nvr' | tr -d ' ')\" = BK ] && cmp -s '$work/tonecd/tvmark.nvr' '$work/tvnv-out/cdtv.nvr'"
else
	for t in cdtv:audio-cd cdtv:sandbox cdtv:save-memory; do
		report "$t" SKIP "no Kickstart 1.3 and CDTV extended ROM (amiga-os-130.rom, amiga-os-130-cdtv-ext.rom in AMIGA_KICKSTARTS)"
	done
fi

folder cdwrong '{"model":"CD32","kickstart":"aros"}' "$prog"
printf '{"disc":["prog.adf"]}' > "$work/cdwrong/slots"
nat cdwrong cdwrong --frames 1
folder nocd '{"model":"CD32","kickstart":"aros"}'
printf '{"disc":[]}' > "$work/nocd/slots"
nat nocd nocd --frames 1
check "refused:cd-model" "a CD32 with no disc, or with a floppy disk where its disc goes, is refused, and says so" \
	sh -c "grep -q 'Init failed.*error.no_disc' '$work/nocd.out' '$work/nocd.err' && grep -q 'Init failed.*error.not_cd.prog.adf' '$work/cdwrong.out' '$work/cdwrong.err'"

echo
echo "$ok passed, $failed failed, $skipped skipped"
[ "$failed" -eq 0 ]

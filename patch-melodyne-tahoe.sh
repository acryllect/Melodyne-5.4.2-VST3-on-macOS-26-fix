#!/bin/sh
# Fix Melodyne 5.4.2.006 VST3 / AU / AAX loading natively on macOS 26.4+
# (Apple Silicon). Patches one instruction in the shared MelodyneCoreF
# arm64 slice and re-signs the bundle ad-hoc.
# Does not reinstall or update Melodyne.
set -e

SBB="${1:-/Library/Application Support/Celemony/Bundles/MelodyneCoreF-5.4.2.006.sbb}"
SBB="${SBB%/}"
BIN="$SBB/Contents/MacOS/MelodyneCoreF"

if [ "$#" -eq 0 ] && [ "$(id -u)" -ne 0 ]; then
  echo "error: run this with sudo:" >&2
  echo "  sudo sh \"$0\"" >&2
  exit 1
fi

if [ ! -f "$BIN" ]; then
  echo "error: not found: $BIN" >&2
  echo "This fix is for Melodyne 5.4.2.006. Is that the installed version?" >&2
  exit 1
fi

result="$(/usr/bin/python3 - "$SBB" "$BIN" <<'PY'
import os, shutil, struct, sys

sbb, path = sys.argv[1], sys.argv[2]
PATCH_VADDR = 0x13BA8
OLD = bytes.fromhex('1f2003d5')  # nop
NEW = bytes.fromhex('20008052')  # mov w0, #1

def die(msg):
    print('error: ' + msg, file=sys.stderr)
    sys.exit(1)

data = bytearray(open(path, 'rb').read())
magic = struct.unpack('>I', data[:4])[0]
if magic not in (0xCAFEBABE, 0xCAFEBABF):
    die('not a universal (fat) Mach-O binary; unexpected build')

n = struct.unpack('>I', data[4:8])[0]
slice_off = slice_size = None
for i in range(n):
    cpu, sub, off, size, align = struct.unpack('>IIIII', data[8 + 20 * i:8 + 20 * i + 20])
    if cpu == 0x0100000C:  # CPU_TYPE_ARM64
        slice_off, slice_size = off, size
        break
if slice_off is None:
    die('no arm64 slice found; this fix is for Apple Silicon')

sl = data[slice_off:slice_off + slice_size]
if struct.unpack('<I', sl[:4])[0] != 0xFEEDFACF:
    die('unexpected Mach-O header in arm64 slice')

ncmds = struct.unpack('<I', sl[16:20])[0]
pos = 32
file_off = None
for _ in range(ncmds):
    cmd, cmdsize = struct.unpack('<II', sl[pos:pos + 8])
    if cmd == 0x19:  # LC_SEGMENT_64
        if sl[pos + 8:pos + 24].rstrip(b'\0') == b'__TEXT':
            vmaddr, vmsize, foff, fsize = struct.unpack('<QQQQ', sl[pos + 24:pos + 56])
            if vmaddr <= PATCH_VADDR < vmaddr + vmsize:
                file_off = slice_off + foff + (PATCH_VADDR - vmaddr)
                break
    pos += cmdsize
if file_off is None:
    die('could not map the patch address to a file offset')

cur = bytes(data[file_off:file_off + 4])
if cur == NEW:
    print('already')
    sys.exit(0)
if cur != OLD:
    die('unexpected bytes at 0x%x (%s). This is a different Melodyne build; nothing was changed.' % (PATCH_VADDR, cur.hex()))

backup = sbb + '.bak-original'
if not os.path.exists(backup):
    shutil.copytree(sbb, backup, symlinks=True)
    print('backup: ' + backup)

data[file_off:file_off + 4] = NEW
open(path, 'wb').write(data)
print('patched')
PY
)"

echo "$result" | grep -v '^patched$' | grep -v '^already$' || true

case "$result" in
  *already*)
    echo "Already patched: $BIN"
    /usr/bin/codesign --verify --strict --verbose=2 "$SBB"
    exit 0
    ;;
  *patched*)
    echo "Patched arm64 instruction at 0x13ba8 (nop -> mov w0, #1)."
    echo "Re-signing $SBB ..."
    /usr/bin/codesign --force --sign - "$SBB" >/dev/null 2>&1
    /usr/bin/codesign --verify --strict --verbose=2 "$SBB"
    echo "Done. Restart your DAW."
    ;;
  *)
    echo "error: unexpected result from patch step" >&2
    exit 1
    ;;
esac

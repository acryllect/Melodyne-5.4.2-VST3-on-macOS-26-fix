#!/bin/sh
# Restore the original MelodyneCoreF bundle from the backup made by
# patch-melodyne-tahoe.sh.
set -e

SBB="${1:-/Library/Application Support/Celemony/Bundles/MelodyneCoreF-5.4.2.006.sbb}"
SBB="${SBB%/}"
BACKUP="$SBB.bak-original"

if [ "$#" -eq 0 ] && [ "$(id -u)" -ne 0 ]; then
  echo "error: run this with sudo:" >&2
  echo "  sudo sh \"$0\"" >&2
  exit 1
fi

if [ ! -d "$BACKUP" ]; then
  echo "error: backup not found: $BACKUP" >&2
  exit 1
fi

rm -rf "$SBB"
mv "$BACKUP" "$SBB"
echo "Restored original bundle: $SBB"
/usr/bin/codesign --verify --strict --verbose=2 "$SBB"
echo "Done. Restart your DAW."

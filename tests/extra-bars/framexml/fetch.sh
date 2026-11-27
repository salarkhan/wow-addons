#!/bin/sh
# Downloads Blizzard's restricted-environment Lua (the secure handler
# implementation) for the WoW Forever client from the public wow-ui-source
# mirror, at a pinned commit, and verifies each file against MANIFEST.
#
# The files are cached in framexml/cache/ (gitignored) rather than committed.
# run.lua calls this automatically when the cache is missing.
#
# To move to a newer client build: change COMMIT, delete cache/, run with
# --update-manifest, review the diff of MANIFEST, then re-run the harness.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
COMMIT=d9c22e32cb240afb82bb2ecefbb78ef935333f59   # Gethe/wow-ui-source@forever, 1.60.1 (71139)
BASE="https://raw.githubusercontent.com/Gethe/wow-ui-source/$COMMIT/Interface/AddOns/Blizzard_RestrictedAddOnEnvironment"
FILES="RestrictedInfrastructure.lua RestrictedEnvironment.lua RestrictedExecution.lua RestrictedFrames.lua SecureHandlers.lua SecureHandlerTemplates.xml SecureStateDriver.lua"
mkdir -p "$here/cache"
for f in $FILES; do
  [ -s "$here/cache/$f" ] || curl -fsSL "$BASE/$f" -o "$here/cache/$f"
done
cd "$here/cache"
if [ "${1:-}" = "--update-manifest" ]; then
  { echo "# $COMMIT"; for f in $FILES; do shasum -a 256 "$f"; done; } > "$here/MANIFEST"
  echo "MANIFEST updated"
else
  grep -v '^#' "$here/MANIFEST" | shasum -a 256 -c --quiet -
fi

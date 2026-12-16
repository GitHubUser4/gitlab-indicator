#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# The build Mac has CommandLineTools only. Its Testing.framework lives outside
# the default search paths, so point the compiler and linker at it explicitly.
# On a Mac with full Xcode, plain `swift test` also works.
CLT_FRAMEWORKS="/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
if [ -d "$CLT_FRAMEWORKS/Testing.framework" ]; then
  swift test \
    -Xswiftc -F -Xswiftc "$CLT_FRAMEWORKS" \
    -Xlinker -F -Xlinker "$CLT_FRAMEWORKS" \
    -Xlinker -rpath -Xlinker "$CLT_FRAMEWORKS"
else
  swift test
fi

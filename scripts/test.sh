#!/bin/bash
# Runs unit tests. Works with Xcode or with only the Command Line Tools installed.
set -euo pipefail
cd "$(dirname "$0")/.."
F=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
if [ -d "$F/Testing.framework" ] && ! xcode-select -p | grep -q Xcode.app; then
  swift test -Xswiftc -F"$F" -Xlinker -F"$F" -Xlinker -rpath -Xlinker "$F" "$@"
else
  swift test "$@"
fi

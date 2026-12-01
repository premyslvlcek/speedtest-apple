#!/bin/bash
#
# Selects the newest released Xcode on the runner (Xcode_<version>.app, betas left out) and prints it, so CI always
# builds with the latest toolchain without naming a version in the workflow.
#
# Usage: .github/scripts/select-newest-xcode.sh
#

set -eo pipefail

xcode=$(ls -d /Applications/Xcode_[0-9]*.app | grep -Eiv 'beta|_rc' | sort -V | tail -n 1)
if [ -z "$xcode" ]; then
    echo "No Xcode found in /Applications" >&2
    exit 1
fi

echo "Available: $(ls -d /Applications/Xcode_*.app | xargs -n 1 basename | tr '\n' ' ')"
echo "Selecting $xcode"
sudo xcode-select -s "$xcode"

#!/bin/bash
#
# Formats Swift sources with the SwiftFormat version pinned in the Mintfile.
#
#   ./swiftformat.sh                 format Lopecast, LopecastPackage and LopecastUITests
#   ./swiftformat.sh --lint          report what would change and fail instead of rewriting (CI)
#   ./swiftformat.sh [--lint] paths  only the given paths
#

set -eo pipefail
cd "$(dirname "$0")"

mode=()
if [[ "$1" == "--lint" ]]; then
    mode=(--lint)
    shift
fi

targets=("$@")
if [[ ${#targets[@]} -eq 0 ]]; then
    for path in Lopecast LopecastPackage LopecastUITests; do
        if [[ -e "$path" ]]; then
            targets+=("$path")
        fi
    done
fi

mint run swiftformat "${targets[@]}" "${mode[@]}" \
    --exclude "**/.build,**/.swiftpm,**/DerivedData" \
    --swiftversion 6.3 \
    --languagemode 6 \
    --disable redundantSelf \
    --trailing-commas never \
    --disable andOperator \
    --disable redundantSwiftTestingSuite,swiftTestingTestCaseNames,blankLinesBetweenImports \
    --enable sortSwitchCases,blankLineAfterSwitchCase

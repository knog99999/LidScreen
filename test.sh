#!/bin/sh
set -eu
cd "$(dirname "$0")"
dir=$(mktemp -d "${TMPDIR:-/tmp}/LidScreenTests.XXXXXXXX")
xcrun clang -fobjc-arc -O2 -Wall -Werror -framework Foundation Tests.m -o "$dir/tests"
"$dir/tests"

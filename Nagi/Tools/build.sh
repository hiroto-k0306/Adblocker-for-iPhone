#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
python3 -B Tools/generate.py "$@"
work=$(mktemp -d "${TMPDIR:-/tmp}/nagi-build.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
link=
if [ "$(uname -s)" = Linux ]; then link=-lcrypto; fi
swiftc -swift-version 5 -O Shared/Models.swift Engine/FilterSource.swift Engine/Compiler.swift Tools/main.swift $link -o "$work/compile"
"$work/compile" "$@"

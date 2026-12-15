#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/nagi-tests.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
link=
if [ "$(uname -s)" = Linux ]; then link=-lcrypto; fi
swiftc -swift-version 5 -O Shared/*.swift Engine/*.swift Tests/EngineTests.swift $link -o "$work/engine-tests"
"$work/engine-tests"

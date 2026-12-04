#!/bin/zsh
# Builds and runs the mouse-logic checks (does not touch the installed app or its settings).
set -e
cd "${0:A:h}/.."
out="${TMPDIR:-/tmp}/deskhelper-selftest"
swiftc -swift-version 5 selftest/main.swift scroll.swift settings.swift actions.swift -o "$out" && "$out"

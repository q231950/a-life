#!/usr/bin/env bash
# Checks the rules between a*life's modules that the package graph can't
# see, because the lot is in the app target and RealityKit is a system
# framework (see "The rules" in docs/architecture.md):
#
# - ALifeSharedUI and ALifeMinimal don't import RealityKit: neither knows
#   the lot.
# - ALifeMinimal doesn't touch the platform's sound (ALifeAudio, PhononTTS,
#   AVFoundation, Speech, MediaPlayer): it is handed what it needs through
#   protocols, so it previews with fakes and works where there's no
#   microphone.
# - ALifeAudio is the platform's sound with no views: no SwiftUI, UIKit,
#   AppKit or RealityKit, and neither interface's module.
# - ALifeVoice is talking as logic only: no SwiftUI, UIKit, AppKit,
#   RealityKit, AVFoundation, Speech or PhononTTS. The platform hands in the
#   microphone and the voices, so it is tested on Linux with fakes. (The
#   Linux build would fail on most of these too, but not on all of them
#   behind #if canImport.)
# - In the app, only RootView.swift imports ALifeMinimal; none of the lot's
#   files do.
# - ALifeFakes is for tests and previews only: outside ALifeKit's tests,
#   only a *Previews.swift file in ALifeAppleKit may import it, and nothing
#   in the app or in ALifeKit's other modules does.
#
# The rest is the package graph's: CI builds ALifeAppleKit with
# --explicit-target-dependency-import-check error, and ALifeKit on Linux.
#
# Run it from anywhere: scripts/check-module-boundaries.sh

set -euo pipefail
cd "$(dirname "$0")/.."

failed=0

# Lines in Swift files under the paths given after the module that import
# it, in any of import's forms (@testable, @_spi(…), import struct …), as
# file:line: text. Paths that don't exist are skipped.
imports_of() {
    local module=$1
    shift
    local paths=()
    for path in "$@"; do
        [[ -e $path ]] && paths+=("$path")
    done
    ((${#paths[@]} > 0)) || return 0
    grep -rnE --include='*.swift' \
        "^[[:space:]]*(@[[:alnum:]_]+(\([^)]*\))?[[:space:]]+)*import[[:space:]]+([[:alpha:]]+[[:space:]]+)?${module}([[:space:].]|$)" \
        "${paths[@]}" || true
}

# Fails with `rule` for each of the lines given, one per line.
fail_on() {
    local rule=$1
    local lines=$2
    [[ -n $lines ]] || return 0
    echo "✗ $rule:" >&2
    echo "$lines" | sed 's/^/    /' >&2
    failed=1
}

fail_on "ALifeSharedUI and ALifeMinimal mustn't import RealityKit" \
    "$(imports_of RealityKit ALifeAppleKit/Sources/ALifeSharedUI ALifeAppleKit/Sources/ALifeMinimal)"

for module in ALifeAudio PhononTTS AVFoundation Speech MediaPlayer; do
    fail_on "ALifeMinimal mustn't import $module" \
        "$(imports_of "$module" ALifeAppleKit/Sources/ALifeMinimal)"
done

for module in SwiftUI UIKit AppKit RealityKit ALifeSharedUI ALifeMinimal; do
    fail_on "ALifeAudio mustn't import $module" \
        "$(imports_of "$module" ALifeAppleKit/Sources/ALifeAudio)"
done

for module in SwiftUI UIKit AppKit RealityKit AVFoundation Speech PhononTTS ALifeAudio; do
    fail_on "ALifeVoice mustn't import $module" \
        "$(imports_of "$module" ALifeKit/Sources/ALifeVoice)"
done

fail_on "Only ALife/RootView.swift may import ALifeMinimal in the app" \
    "$(imports_of ALifeMinimal ALife | grep -v '^ALife/RootView\.swift:' || true)"

fail_on "ALifeFakes is for tests and previews only (a *Previews.swift file in ALifeAppleKit)" \
    "$(imports_of ALifeFakes ALife ALifeKit/Sources ALifeAppleKit/Sources \
        | grep -v '^ALifeKit/Sources/ALifeFakes/' \
        | grep -vE '^ALifeAppleKit/Sources/[^:]*Previews\.swift:' || true)"

if ((failed)); then
    echo "The module boundaries are bent: see above, and \"The rules\" in docs/architecture.md." >&2
    exit 1
fi
echo "✓ The module boundaries hold."

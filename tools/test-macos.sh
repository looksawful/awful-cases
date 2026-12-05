#!/bin/sh
# Default: no global shortcut registration.
# --hotkeys: include native registration tests; run in an isolated session.
# --ax-capability: test raw AX writing only in our own disposable editor.
# --ax-live: open a temporary synthetic editor; requires an active desktop.
# --clipboard-live: real copy/paste into the disposable editor; requires an active desktop.
# --probe-shared: run the known unresolved Carbon conflict diagnostic (see #49).
set -eu
case "${1-}" in
    ""|--hotkeys|--probe-shared|--ax-live|--ax-capability|--clipboard-live) ;;
    *) echo "Usage: sh tools/test-macos.sh [--hotkeys|--probe-shared|--ax-live|--ax-capability|--clipboard-live]" >&2; exit 2 ;;
esac
test "$#" -le 1
cd "$(dirname "$0")/.."
out=test-results/macos
mkdir -p "$out"
if [ "${1-}" = "--ax-live" ] || [ "${1-}" = "--ax-capability" ] || [ "${1-}" = "--clipboard-live" ]; then
    swiftc -warnings-as-errors macos/CaseTransform.swift macos/Selection.swift macos/AXSelection.swift macos/LayoutCorrection.swift macos/CaseService.swift macos/RichHTML.swift macos/ClipboardActions.swift macos/tests/ax/main.swift -o "$out/ax-tests"
    if [ "$1" = "--ax-capability" ]; then
        "$out/ax-tests" --capability
    elif [ "$1" = "--clipboard-live" ]; then
        "$out/ax-tests" --clipboard-live
    else
        "$out/ax-tests"
    fi
    exit
fi
if [ "${1-}" = "--probe-shared" ]; then
    swiftc -warnings-as-errors macos/CaseTransform.swift macos/Hotkeys.swift macos/tests/hotkeys/main.swift -o "$out/hotkey-tests"
    "$out/hotkey-tests" --probe-shared
    exit
fi
swiftc -warnings-as-errors macos/CaseTransform.swift macos/tests/main.swift -o "$out/case-tests"
"$out/case-tests" tests/case-contract.json
swiftc -warnings-as-errors macos/CaseTransform.swift macos/Selection.swift macos/AXSelection.swift macos/tests/selection/main.swift -o "$out/selection-tests"
"$out/selection-tests"
swiftc -warnings-as-errors macos/CaseTransform.swift macos/LayoutCorrection.swift macos/CaseService.swift macos/tests/actions/main.swift -o "$out/action-tests"
"$out/action-tests"
swiftc -warnings-as-errors macos/CaseTransform.swift macos/LayoutCorrection.swift macos/CaseService.swift macos/tests/layout/main.swift -o "$out/layout-tests"
"$out/layout-tests"
swiftc -warnings-as-errors macos/CaseTransform.swift macos/LayoutCorrection.swift macos/CaseService.swift macos/Selection.swift macos/RichHTML.swift macos/ClipboardActions.swift macos/tests/clipboard/main.swift -o "$out/clipboard-tests"
"$out/clipboard-tests"
if [ "${1-}" = "--hotkeys" ]; then
    swiftc -warnings-as-errors macos/CaseTransform.swift macos/Hotkeys.swift macos/tests/hotkeys/main.swift -o "$out/hotkey-tests"
    "$out/hotkey-tests"
else
    echo "Global hotkey tests skipped; use --hotkeys in an isolated session."
fi

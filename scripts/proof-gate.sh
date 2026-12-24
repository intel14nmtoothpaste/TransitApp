#!/usr/bin/env bash

set -u
set -o pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
cd "$REPO_ROOT"

WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/transit-proof-gate.XXXXXX")
trap 'rm -rf "$WORK_DIR"' EXIT

FAILED=0

run_check() {
    label=$1
    shift
    log_file="$WORK_DIR/${label//[^a-zA-Z0-9]/_}.log"

    printf 'RUN: %s\n' "$label"
    if "$@" >"$log_file" 2>&1; then
        printf 'PASS: %s\n' "$label"
        if [ -s "$log_file" ]; then
            tail -n 3 "$log_file"
        fi
    else
        status=$?
        printf 'FAIL: %s (exit %s)\n' "$label" "$status"
        tail -n 40 "$log_file"
        FAILED=1
    fi
}

run_check "Static analysis and typecheck" \
    xcodebuild -quiet clean build analyze \
    -scheme TransitApp \
    -project TransitApp.xcodeproj \
    -configuration Debug \
    -sdk iphonesimulator \
    -destination 'generic/platform=iOS Simulator' \
    CODE_SIGNING_ALLOWED=NO

SIMULATOR_LOG="$WORK_DIR/simulator-selection.log"
SIMULATOR_ID=$(
    xcrun simctl list devices available -j 2>"$SIMULATOR_LOG" |
        ruby -rjson -e '
          devices = JSON.parse(STDIN.read).fetch("devices")
          iphones = devices.values.flatten.select { |device| device["name"].start_with?("iPhone") }
          selected = iphones.min_by { |device| [device.fetch("name"), device.fetch("udid")] }
          abort("No available iPhone simulator found") unless selected
          puts selected.fetch("udid")
        ' 2>>"$SIMULATOR_LOG"
)
SIMULATOR_STATUS=$?
if [ "$SIMULATOR_STATUS" -eq 0 ] && [ -n "$SIMULATOR_ID" ]; then
    run_check "Unit and UI tests" \
        xcodebuild -quiet test \
        -scheme TransitApp \
        -project TransitApp.xcodeproj \
        -destination "platform=iOS Simulator,id=$SIMULATOR_ID" \
        CODE_SIGNING_ALLOWED=NO
else
    printf 'FAIL: Unit and UI tests (no available iPhone simulator)\n'
    if [ -s "$SIMULATOR_LOG" ]; then
        tail -n 8 "$SIMULATOR_LOG"
    fi
    FAILED=1
fi

BENCHMARK="$WORK_DIR/nearby-stops-benchmark"
run_check "Deterministic nearby-stop property check" \
    swiftc \
    TransitApp/TransitDomain.swift \
    TransitApp/TransitAggregation.swift \
    TransitApp/TransitAPI.swift \
    TransitApp/TransitRepository.swift \
    Benchmarks/nearby-stops.swift \
    -o "$BENCHMARK"
if [ -x "$BENCHMARK" ]; then
    run_check "Run nearby-stop property check" "$BENCHMARK"
else
    printf 'FAIL: Run nearby-stop property check (benchmark compilation failed)\n'
    FAILED=1
fi

printf '\nInstall command:\n'
printf '%s\n' 'npx skills add backnotprop/pstack'

if [ "$FAILED" -ne 0 ]; then
    printf '\nPROOF GATE: FAIL\n'
    exit 1
fi

printf '\nPROOF GATE: PASS\n'

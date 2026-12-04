#!/bin/bash
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.

# Unified shard test entry point - drives dev/bots/test.dart via SHARD/SUBSHARD env vars.
# Usage: run_shard_test.sh <shard> [subshard] [extra_args...]
# Example: run_shard_test.sh framework_tests libraries
# Extra args are forwarded to dart dev/bots/test.dart (e.g. --coverage).
#
# Automatically retries on segfault (exit code -6/139) caused by concurrent
# flutter test processes competing for shared cache under FLUTTER_ALREADY_LOCKED.
# Also retries on asset write conflicts ("Could not write file to") when
# parallel shards race on building build/unit_test_assets/shaders/*.spirv.
# Also retries transient pub fetch failures ("Failed to update packages")
# in tool_tests_commands' packages workspace tests.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FLUTTER_ROOT="$SCRIPT_DIR/../.."

SHARD="${1:?Usage: run_shard_test.sh <shard> [subshard] [extra_args...]}"
shift
# Optional subshard: only treat $1 as a subshard name when it is not an
# option flag, so 'run_shard_test.sh analyze --coverage ...' keeps the
# flags in EXTRA_ARGS instead of swallowing them into SUBSHARD.
SUBSHARD=""
if [ $# -gt 0 ] && [[ "$1" != --* ]]; then
    SUBSHARD="$1"
    shift
fi
EXTRA_ARGS=("$@")

export OHOS_CI=true
export PUB_CACHE="${PUB_CACHE:-$WORK_DIR/pub_cache_shared}"
export FLUTTER_ALREADY_LOCKED=true

MAX_RETRIES=2

LOG_DIR="$WORK_DIR/Archive/out/unit_tests_logs"
mkdir -p "$LOG_DIR"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)

SUBSHARD_SUFFIX=""
for var in OHOS_LIBRARIES_SUBSHARD OHOS_WIDGETS_SUBSHARD OHOS_NON_MATERIAL_SUBSHARD; do
    if [ -n "${!var}" ]; then
        SUBSHARD_SUFFIX="_${!var}"
        break
    fi
done
if [ "$OHOS_LIBRARIES_SUBSHARD" = "non_material" ] && [ -n "$OHOS_NON_MATERIAL_SUBSHARD" ]; then
    SUBSHARD_SUFFIX="_non_material_${OHOS_NON_MATERIAL_SUBSHARD}"
fi
# Unique per-shard subdirectory under test_output/: each shard writes its
# diagnostics there and collects only from it, so concurrent shards cannot
# grab each other's error logs / metrics / result files.
export TEST_OUTPUT_SUBDIR="${SHARD}_${SUBSHARD:-all}${SUBSHARD_SUFFIX}"
LOG_FILE="$LOG_DIR/${SHARD}_${SUBSHARD:-all}${SUBSHARD_SUFFIX}_$TIMESTAMP.log"

echo "[$(date +%H:%M:%S)] START: SHARD=$SHARD SUBSHARD=$SUBSHARD" | tee "$LOG_FILE"

run_test() {
    cd "$FLUTTER_ROOT"
    # --no-dds: with --coverage, `flutter test` starts a VM service in every
    # flutter_tester and a Dart Development Service process (~32 MB) in front
    # of each; the exited ones stay as zombies until the tool exits (build
    # 20261203-1-00292: 189 alive, 974 zombies across the shard pool). The
    # tool collects coverage through the tester's VM service directly without
    # it. test.dart forwards unknown args to every `flutter test` of the shard.
    # --concurrency=12: by default `flutter test` runs half of
    # Platform.numberOfProcessors test runners per shard, so the pool's
    # flutter_tester population - its largest memory item - is set by the
    # machine's core count, not by the pool cap. Pinning it keeps the pool's
    # footprint proportional to the number of shards it runs at once.
    local -a cmd=(dart dev/bots/test.dart --no-dds --concurrency=12)
    if [ ${#EXTRA_ARGS[@]} -gt 0 ]; then
        cmd+=("${EXTRA_ARGS[@]}")
    fi
    if [ -n "$SUBSHARD" ]; then
        SHARD="$SHARD" SUBSHARD="$SUBSHARD" "${cmd[@]}" 2>&1 | tee -a "$LOG_FILE"
    else
        SHARD="$SHARD" "${cmd[@]}" 2>&1 | tee -a "$LOG_FILE"
    fi
    return ${PIPESTATUS[0]}
}

attempt=0
exit_code=0

while [ $attempt -le $MAX_RETRIES ]; do
    log_offset=$(wc -c < "$LOG_FILE")
    run_test
    exit_code=$?

    # SIGABRT: exit code 134 (signal 6), SIGSEGV: exit code 139 (signal 11)
    if [ $exit_code -eq 134 ] || [ $exit_code -eq 139 ]; then
        attempt=$((attempt + 1))
        if [ $attempt -le $MAX_RETRIES ]; then
            echo "[$(date +%H:%M:%S)] RETRY ($attempt/$MAX_RETRIES): SHARD=$SHARD SUBSHARD=$SUBSHARD (segfault exit=$exit_code)" | tee -a "$LOG_FILE"
            sleep 10
            continue
        fi
    fi

    # Asset write/copy conflict: exit code 1 with a race signature in the current
    # attempt's log. 3.47 races on build/unit_test_assets/NativeAssetsManifest.json
    # (build 20261113-1-00073: "Cannot copy file to ..." in framework_tests/libraries_2_3,
    # exit 1 in 8s while 8 shards started together) and the older shaders/*.spirv
    # conflict surfaces as "Could not write file to". Additionally, test.dart
    # reports a child killed by SIGABRT/SIGSEGV as "exit code -6"/"exit code
    # -11" in its error banner and then exits 1 itself, so the signal-derived
    # 134/139 codes never reach the check above (build 20261123-1-00208:
    # framework_tests/widget_extras died in flutter_gallery tests with no
    # retry fired). A third family is the transient pub fetch:
    # tool_tests_commands' packages workspace cases run a real `dart
    # pub get` against the pub mirror, and a mirror failure mid-transfer
    # exits 1 with "Failed to update packages" — the test's mockStdio
    # swallows pub's stderr, so that tool-exit line is the only signature
    # (build 20261201-1-00215: 1 of 860 cases, no retry fired). A
    # deterministic failure stays red: every retry fails identically and
    # MAX_RETRIES exhausts. All transient
    # per-shard; a retry after a short backoff passes.
    if [ $exit_code -eq 1 ] && tail -c +$((log_offset + 1)) "$LOG_FILE" | grep -Eq "Could not write file to|Cannot copy file to|failed to copy file|exited with exit code -6|exited with exit code -11|Failed to update packages"; then
        attempt=$((attempt + 1))
        if [ $attempt -le $MAX_RETRIES ]; then
            echo "[$(date +%H:%M:%S)] RETRY ($attempt/$MAX_RETRIES): SHARD=$SHARD SUBSHARD=$SUBSHARD (transient failure: asset conflict, SIGABRT/SIGSEGV, or pub fetch)" | tee -a "$LOG_FILE"
            sleep 15
            continue
        fi
    fi

    break
done

# Collect JSON reports from this shard's own test_output/ subdirectory
# (concurrent shards own disjoint subdirectories — never collect from the
# shared root, or a finishing shard would grab shards still in flight).
REPORT_DIR="$LOG_DIR/reports/${SHARD}_${SUBSHARD:-all}${SUBSHARD_SUFFIX}"
OHOS_OUTPUT_SUB="$FLUTTER_ROOT/test_output/${TEST_OUTPUT_SUBDIR:-}"
if [ -d "$OHOS_OUTPUT_SUB" ]; then
    mkdir -p "$REPORT_DIR"
    for f in "$OHOS_OUTPUT_SUB"/*; do
        [ -f "$f" ] && mv "$f" "$REPORT_DIR/"
    done
    rmdir "$OHOS_OUTPUT_SUB" 2>/dev/null
elif [ -n "$(find "$FLUTTER_ROOT/test_output" -maxdepth 1 -type f \( -name "*.log" -o -name "*.json" \) 2>/dev/null)" ]; then
    # Shard subdir missing but loose diagnostics at the shared root: the
    # TEST_OUTPUT_SUBDIR env chain broke somewhere upstream of utils.dart.
    # Not collected (concurrent shards own disjoint subdirs) - say so loudly.
    echo "[WARN] diagnostics at shared test_output root not collected (TEST_OUTPUT_SUBDIR='${TEST_OUTPUT_SUBDIR:-}' chain broken?)" >&2
fi

if [ $exit_code -eq 0 ]; then
    echo "[$(date +%H:%M:%S)] PASS: SHARD=$SHARD SUBSHARD=$SUBSHARD"
else
    echo "[$(date +%H:%M:%S)] FAIL: SHARD=$SHARD SUBSHARD=$SUBSHARD (exit=$exit_code, log=$LOG_FILE)"
fi

exit $exit_code

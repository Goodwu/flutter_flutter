#!/bin/bash
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.

# Single-machine bounded-concurrency shard scheduler for OHOS CI.
#
# Strategy: keep a bounded pool of concurrent flutter test processes,
# launching the next shard as soon as a slot frees. The queue orders heavy
# shards first so the long poles start immediately; the medium and light
# shards are a second wave released WAVE2_DELAY seconds after the pool
# starts (see the queue below).
#
# Rationale (2026-11): wave and pool schedulers measured identical wall
# clocks on the same job; the pool form is kept as the vehicle for
# changed-path shard selection (C4/runIf below) and as a peak-load knob
# (UT_MAX_CONCURRENT). The cap is sized to
# keep every long shard in the first launch batch (see pool-size below):
# it bounds peak load, never the critical path.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FLUTTER_ROOT="$SCRIPT_DIR/../.."

# Standalone-debugging guard: fail fast when the gate-injected WORK_DIR is
# missing — PUB_CACHE, LOG_DIR and the changed-files repo path below all
# derive from it, and an unset WORK_DIR would otherwise resolve those paths
# against the filesystem root instead of aborting.
[ -n "${WORK_DIR:-}" ] || { echo "FATAL: WORK_DIR is not set" >&2; exit 2; }

export OHOS_CI=true
export PUB_CACHE="${PUB_CACHE:-$WORK_DIR/pub_cache_shared}"

LOG_DIR="$WORK_DIR/Archive/out/unit_tests_logs"
mkdir -p "$LOG_DIR"

# Job-scoped cleanup for the HTTP/1.1 override that init_flutter_test_env.sh
# writes to ~/.gitconfig (CI steps are separate shells, so env vars cannot
# carry the setting across steps). Unset it when this - the last consumer -
# finishes. Registered before any early exit so the skip paths clean up too;
# an outer SIGKILL leaves the setting behind, which is harmless (the next
# job's init re-sets the same value idempotently).
cleanup_git_http11() {
    git config --global --unset http.https://github.com.version 2>/dev/null || true
}
trap cleanup_git_http11 EXIT

# Changed files, computed once and shared by both selection layers (the
# engine-only skip-all check and the per-shard runIf match below). Empty =
# fail-open (run everything).
SEL_REPO="$WORK_DIR/third_party/flutter_flutter"
CHANGED_FILES=""
if [ -n "${PR_URL:-}" ] && [ -n "${TARGET_BRANCH:-}" ]; then
    # core.quotePath=false: git escapes non-ASCII paths (e.g. CJK filenames) by
    # default, and quoted lines would match no runIf pattern -> the shard
    # group would be silently skipped (fail-CLOSED, a missed-test direction).
    CHANGED_FILES="$(cd "$SEL_REPO" 2>/dev/null && \
        git -c core.quotePath=false diff --name-only "gitcode/${TARGET_BRANCH}...HEAD" 2>/dev/null)"
fi

# --- Incremental selection: skip all Dart shards on engine-only PRs ---
#
# The 18 Dart shards test packages/** and dev/** of the framework repo,
# executed by the UT job against the pinned bin/cache toolchain
# artifacts (not the PR-built engine), so an engine-only PR leaves every
# shard's inputs unchanged. Engine-side behavior is guarded by the
# compile job, the engine static checks, and smoke; the daily full build
# is the safety net for anything the PR gate misses.
#
# Rules (conservative, fail-open):
#   * Daily builds (no PR_URL) always run everything.
#   * Only files under engine/** count as engine-side. DEPS/DEPS_ohos are
#     deliberately NOT engine-side here: they can bump the pinned Dart
#     toolchain, which changes Dart test inputs -> run everything.
#   * If the diff cannot be computed, run everything (fail-open).
#
# NOTE: this skip is bound to the pinned-artifact wiring. If the UT job
# ever switches to running against the PR-built engine (upstream
# monorepo style), this check must be removed together with it.
should_skip_dart_shards() {
    # $1 = changed-file list (computed once above; empty = fail-open).
    # No --diff-filter=d here: deleted framework files must stay in the
    # list, otherwise a PR that deletes packages/** while touching engine/**
    # would be misclassified as engine-only (caught by AI review).
    [ -n "${PR_URL:-}" ] || return 1
    [ -n "$1" ] || return 1
    if printf '%s\n' "$1" | grep -qvE '^engine/'; then
        return 1
    fi
    return 0
}

if should_skip_dart_shards "$CHANGED_FILES"; then
    echo "[$(date +%H:%M:%S)] Engine-only PR detected - all Dart UT shards skipped"
    echo ""
    echo "=========================================="
    echo "  Parallel Shard Test Summary"
    echo "=========================================="
    echo "  RESULT: SKIPPED (engine-only change, Dart shard inputs unchanged)"
    echo "=========================================="
    exit 0
fi

# --- Concurrent shard pool size ---
# 18 = the 13 heavy shards (3 libraries + 4 non_material + 6 widgets)
# plus the 5 long medium shards (tool_tests_commands, misc, analyze,
# misc2, widget_extras), which the second wave below releases into these
# 5 free slots. The cap must keep every long shard in the
# first batch: with the 23-shard layout, anything queued behind the
# heavy wave only starts once a ~12-min heavy slot frees, which pushes
# the wall clock back out (only <=0.6-min light shards may stay
# queued, which is what the 5 queued entries are). Override via the
# UT_MAX_CONCURRENT environment variable if the shard layout changes.
# Validated: 0/negative would deadlock the launch loop (>= always true), a
# non-numeric value silently disables the cap entirely — both fall back to 18.
#
# Memory: this cap is also the peak-RAM bound. One in-flight shard peaks
# near 3.6GB (~2.5GB compile spike, then a cores/2-wide flutter_tester
# fanout during the test phase), so smaller-memory hosts running this
# suite locally must lower it to fit - measured safe ceiling on a 46GB
# workstation: 10 (UT_MAX_CONCURRENT=10 bash ci/test.sh).
MAX_CONCURRENT="${UT_MAX_CONCURRENT:-18}"
[[ "$MAX_CONCURRENT" =~ ^[1-9][0-9]*$ ]] || MAX_CONCURRENT=18

# Coverage artifacts and per-shard diagnostics from previous builds would
# pollute this build's merged report (the workspace is reused across
# builds; a killed build leaves its test_output subdirs behind) — clear
# both before shards run. Deletion here, not before the merge (the merge
# reads the freshly-written files).
rm -f "$FLUTTER_ROOT/packages/flutter/coverage"/lcov_*.info 2>/dev/null || true
rm -rf "$FLUTTER_ROOT/test_output" 2>/dev/null || true

# --- Helper: launch a shard ---

declare -A SHARD_PIDS

launch_shard() {
    local shard="$1"
    local subshard="${2:-}"
    local extra_env="${3:-}"
    local extra_args="${4:-}"

    env_label=""
    env_export=""
    if [ -n "$extra_env" ]; then
        env_export="$extra_env"
        env_label="_${extra_env#*=}"
    fi

    if [ -n "$subshard" ]; then
        label="${shard}_${subshard}${env_label}"
    else
        label="${shard}_all"
    fi

    # Label must be unique: a duplicate key would overwrite SHARD_PIDS and the
    # overwritten pid would never be waited (its failure silently swallowed).
    if [ -n "${SHARD_PIDS[$label]:-}" ]; then
        echo "FATAL: duplicate shard label '$label'" >&2
        exit 2
    fi

    # Per-shard hard bound (build 00073: 12 subshards hung in flutter test's
    # infinite "loading" for 3.5h until the outer 4h wrapper killed everything).
    # GNU timeout (no --foreground) puts the child in its own process group and
    # kills the whole group on expiry, so run_shard_test.sh -> dart ->
    # flutter_tester die together and `wait` below always returns. The 90-min
    # budget is shared with run_shard_test.sh's internal retries
    # (MAX_RETRIES=2): retries draw from the same budget. NOTE: $env_export/
    # $extra_args are intentionally unquoted (word splitting desired; safe
    # with the default IFS and the glob-free queue entries).
    if [ -n "$subshard" ]; then
        timeout -k 60 5400 env $env_export bash "$SCRIPT_DIR/run_shard_test.sh" "$shard" "$subshard" $extra_args &
    else
        timeout -k 60 5400 env $env_export bash "$SCRIPT_DIR/run_shard_test.sh" "$shard" $extra_args &
    fi
    pid=$!
    SHARD_PIDS[$label]=$pid
    echo "[$(date +%H:%M:%S)] START: $label (pid=$pid)"
}

# --- Shard queue: heavy shards first, then medium, then light ---
# Each entry is "shard|subshard|extra_env|extra_args" (subshard/extra_env/
# extra_args optional). The coverage shards carry their lcov output paths
# as extra_args so the per-shard lcov files can be merged into a summary
# report after all shards finish.
#
# WAVE2_MARK splits the queue into two waves. Everything after the mark is
# held back until WAVE2_DELAY seconds after the pool started: a launching
# shard brings up its toolchain processes and then its first batch of test
# runners, and with all 18 slots filled at once those start-ups stack into
# the job's memory peak. Releasing the second wave later moves the medium
# and light shards' start-up (and their test-runner population) off the
# heavy shards' peak. The hold only applies when a first-wave shard was
# launched (a selection that skips them all releases the second wave at
# once), and the shard phase grows by at most WAVE2_DELAY (the wave-2
# shards start that much later; the heavy long poles are unaffected).

WAVE2_MARK="wave2"
WAVE2_DELAY=180

SHARD_QUEUE=(
    "framework_tests|libraries|OHOS_LIBRARIES_SUBSHARD=1_3|--coverage --coverage-path=coverage/lcov_libraries_1_3.info"
    "framework_tests|libraries|OHOS_LIBRARIES_SUBSHARD=2_3|--coverage --coverage-path=coverage/lcov_libraries_2_3.info"
    "framework_tests|libraries|OHOS_LIBRARIES_SUBSHARD=3_3|--coverage --coverage-path=coverage/lcov_libraries_3_3.info"
    "framework_tests|libraries|OHOS_LIBRARIES_SUBSHARD=non_material OHOS_NON_MATERIAL_SUBSHARD=1_4|--coverage --coverage-path=coverage/lcov_libraries_non_material_1_4.info"
    "framework_tests|libraries|OHOS_LIBRARIES_SUBSHARD=non_material OHOS_NON_MATERIAL_SUBSHARD=2_4|--coverage --coverage-path=coverage/lcov_libraries_non_material_2_4.info"
    "framework_tests|libraries|OHOS_LIBRARIES_SUBSHARD=non_material OHOS_NON_MATERIAL_SUBSHARD=3_4|--coverage --coverage-path=coverage/lcov_libraries_non_material_3_4.info"
    "framework_tests|libraries|OHOS_LIBRARIES_SUBSHARD=non_material OHOS_NON_MATERIAL_SUBSHARD=4_4|--coverage --coverage-path=coverage/lcov_libraries_non_material_4_4.info"
    "framework_tests|widgets|OHOS_WIDGETS_SUBSHARD=1_6|--coverage --coverage-path=coverage/lcov_widgets_1_6.info"
    "framework_tests|widgets|OHOS_WIDGETS_SUBSHARD=2_6|--coverage --coverage-path=coverage/lcov_widgets_2_6.info"
    "framework_tests|widgets|OHOS_WIDGETS_SUBSHARD=3_6|--coverage --coverage-path=coverage/lcov_widgets_3_6.info"
    "framework_tests|widgets|OHOS_WIDGETS_SUBSHARD=4_6|--coverage --coverage-path=coverage/lcov_widgets_4_6.info"
    "framework_tests|widgets|OHOS_WIDGETS_SUBSHARD=5_6|--coverage --coverage-path=coverage/lcov_widgets_5_6.info"
    "framework_tests|widgets|OHOS_WIDGETS_SUBSHARD=6_6|--coverage --coverage-path=coverage/lcov_widgets_6_6.info"
    "$WAVE2_MARK"
    "tool_tests_commands|"
    "framework_tests|misc|"
    "analyze|"
    "framework_tests|misc2|"
    "framework_tests|widget_extras|"
    "framework_tests|misc3|"
    "framework_tests|slow|"
    "tool_tests|general|"
    "snippets|"
    "tool_host_cross_arch_tests|"
)

# --- Per-shard changed-path selection (upstream .ci.yaml runIf lists) ---
#
# Ports upstream flutter's runIf lists onto our shards: a shard runs
# only when at least one changed file matches the runIf patterns of its
# upstream counterpart. Lists are verbatim upstream plus the OHOS
# pipeline-file analogs (DEPS_ohos / .ci_ohos.yaml / ci/** for the
# upstream DEPS / .ci.yaml entries) - DEPS_ohos pins the Dart SDK, so a
# DEPS_ohos-only PR must run every shard.
#
# Mapping notes:
#   * non_material is the OHOS split of the upstream libraries pool
#     (all packages/flutter/test dirs except widgets and material) ->
#     framework group. (Upstream "misc" runs directories OTHER than
#     packages/flutter - a different pool.)
#   * misc/misc2/misc3 run other-package tests; no exact upstream
#     counterpart, conservatively mapped to the upstream misc list.
#   * widget_extras is OHOS-specific; conservatively framework.
#   * analyze, snippets, tool_host_cross_arch_tests have no upstream
#     Linux target at all -> always run (conservative; the closest
#     upstream analogs are Mac-only targets carrying the tool list).
# Fail-open: an empty or uncomputable diff runs everything. The
# upstream lists are inclusive (framework lists carry
# packages/flutter_tools/**), so this only skips shards whose listed
# paths the PR does not touch at all (e.g. docs-only changes).

FRAMEWORK_IF='^(dev/|packages/flutter/|packages/flutter_driver/|packages/integration_test/|packages/flutter_localizations/|packages/fuchsia_remote_debug_protocol/|packages/flutter_test/|packages/flutter_goldens/|packages/flutter_tools/|bin/|\.ci\.yaml$|\.ci_ohos\.yaml$|ci/|engine/|DEPS$|DEPS_ohos$)'
MISC_IF='^(dev/|examples/api/|packages/flutter/|packages/flutter_driver/|packages/integration_test/|packages/flutter_localizations/|packages/fuchsia_remote_debug_protocol/|packages/flutter_test/|packages/flutter_goldens/|packages/flutter_tools/|bin/|\.ci\.yaml$|\.ci_ohos\.yaml$|ci/|engine/|DEPS$|DEPS_ohos$)'
TOOL_IF='^(dev/|packages/flutter_tools/|bin/|\.ci\.yaml$|\.ci_ohos\.yaml$|ci/|engine/|DEPS$|DEPS_ohos$)'

shard_selected() {
    [ -n "${PR_URL:-}" ] && [ -n "$CHANGED_FILES" ] || return 0
    local key="$1" patterns=""
    case "$key" in
        framework) patterns="$FRAMEWORK_IF" ;;
        misc)      patterns="$MISC_IF" ;;
        tool)      patterns="$TOOL_IF" ;;
        *) return 0 ;;
    esac
    printf '%s\n' "$CHANGED_FILES" | grep -qE "$patterns"
}

# Map a queue entry to its upstream counterpart's selection group.
# non_material is the OHOS split of the upstream libraries pool -> the
# framework list (upstream "misc" runs other packages, a different
# pool). misc/misc2/misc3 run other-package tests with no exact
# upstream counterpart; conservatively kept on the misc list.
shard_key() {
    case "$1" in
        "framework_tests|libraries"*)       echo framework ;;
        "framework_tests|widgets"*)         echo framework ;;
        "framework_tests|slow"*)            echo framework ;;
        "framework_tests|widget_extras"*)   echo framework ;;
        "framework_tests|misc"*)            echo misc ;;
        "tool_tests_commands|"*)            echo tool ;;
        "tool_tests|general|"*)             echo tool ;;
        *) echo "" ;;
    esac
}

# --- Bounded-concurrency pool ---
# Launch shards while running < MAX_CONCURRENT; poll every 5s and refill
# freed slots from the queue. bash-4.2-safe (no `wait -n`).

launched=0
skipped_selection=0
pool_start=$(date +%s)
for spec in "${SHARD_QUEUE[@]}"; do
    if [ "$spec" = "$WAVE2_MARK" ]; then
        if [ "$launched" -gt 0 ]; then
            hold=$(( WAVE2_DELAY - ($(date +%s) - pool_start) ))
            if [ "$hold" -gt 0 ]; then
                echo "[$(date +%H:%M:%S)] second wave held for ${hold}s (WAVE2_DELAY=${WAVE2_DELAY}s since pool start)"
                sleep "$hold"
            fi
            echo "[$(date +%H:%M:%S)] second wave released"
        fi
        continue
    fi
    sel_key="$(shard_key "$spec")"
    if ! shard_selected "$sel_key"; then
        echo "[$(date +%H:%M:%S)] SKIP (no changed file matches upstream runIf group: $sel_key): $spec"
        skipped_selection=$((skipped_selection + 1))
        continue
    fi
    IFS='|' read -r shard subshard extra_env extra_args <<< "$spec"
    while [ "$(jobs -rp | wc -l)" -ge "$MAX_CONCURRENT" ]; do
        sleep 5
    done
    launch_shard "$shard" "$subshard" "$extra_env" "$extra_args"
    launched=$((launched + 1))
done
[ "$skipped_selection" -gt 0 ] && \
    echo "[$(date +%H:%M:%S)] Selection: $skipped_selection shard(s) skipped by upstream runIf match, $launched launched"

# --- Wait for all shards ---

FAILED_SHARDS=()
PASSED_SHARDS=()

for label in "${!SHARD_PIDS[@]}"; do
    pid=${SHARD_PIDS[$label]}
    if wait $pid; then
        PASSED_SHARDS+=("$label")
    else
        FAILED_SHARDS+=("$label")
    fi
done

# --- Merge sharded coverage data & generate HTML report ---

# Ensure lcov (provides lcov + genhtml) is available; install if missing.
ensure_lcov() {
    if command -v genhtml >/dev/null 2>&1 && command -v lcov >/dev/null 2>&1; then
        return 0
    fi
    echo "[$(date +%H:%M:%S)] lcov not found, attempting installation..."
    if command -v apt-get >/dev/null 2>&1; then
        apt-get update -qq 2>/dev/null || true
        apt-get install -y lcov
    else
        echo "[$(date +%H:%M:%S)] WARN: apt-get not available, cannot install lcov"
        return 1
    fi
}

COVERAGE_DIR="$FLUTTER_ROOT/packages/flutter/coverage"
LCOV_FILES=()
if [ -d "$COVERAGE_DIR" ]; then
    for f in "$COVERAGE_DIR"/lcov_*.info; do
        [ -f "$f" ] && LCOV_FILES+=("$f")
    done
fi

if [ ${#LCOV_FILES[@]} -gt 0 ]; then
    mkdir -p "$LOG_DIR/reports"
    MERGED_LCOV="$COVERAGE_DIR/lcov.info"
    ensure_lcov
    if command -v lcov >/dev/null 2>&1; then
        lcov_args=()
        for f in "${LCOV_FILES[@]}"; do
            lcov_args+=(--add-tracefile "$f")
        done
        lcov "${lcov_args[@]}" --output-file "$MERGED_LCOV" 2>/dev/null \
            || cat "${LCOV_FILES[@]}" > "$MERGED_LCOV"
    else
        cat "${LCOV_FILES[@]}" > "$MERGED_LCOV"
    fi
    cp "$MERGED_LCOV" "$LOG_DIR/reports/lcov.info"
    echo "[$(date +%H:%M:%S)] Coverage: merged ${#LCOV_FILES[@]} file(s) -> $LOG_DIR/reports/lcov.info"

    # Generate HTML report
    HTML_REPORT_DIR="$LOG_DIR/reports/coverage_html"
    if command -v genhtml >/dev/null 2>&1; then
        genhtml "$MERGED_LCOV" -o "$HTML_REPORT_DIR" \
            --no-branch-coverage --ignore-errors source --no-source \
            2>/dev/null && echo "[$(date +%H:%M:%S)] Coverage: HTML report -> $HTML_REPORT_DIR/index.html" \
            || echo "[$(date +%H:%M:%S)] WARN: genhtml failed"
    else
        echo "[$(date +%H:%M:%S)] WARN: genhtml not available, skipping HTML report"
    fi
else
    echo "[$(date +%H:%M:%S)] Coverage: no shard lcov files found"
fi

# --- Summary ---

TOTAL_SHARDS=$((${#PASSED_SHARDS[@]} + ${#FAILED_SHARDS[@]}))

echo ""
echo "=========================================="
echo "  Parallel Shard Test Summary"
echo "=========================================="
echo "  Passed: ${#PASSED_SHARDS[@]} / $TOTAL_SHARDS"
for label in "${PASSED_SHARDS[@]}"; do
    echo "    PASS: $label"
done
if [ ${#FAILED_SHARDS[@]} -gt 0 ]; then
    echo "  Failed: ${#FAILED_SHARDS[@]} / $TOTAL_SHARDS"
    for label in "${FAILED_SHARDS[@]}"; do
        echo "    FAIL: $label"
    done
fi
echo ""

if [ ${#FAILED_SHARDS[@]} -gt 0 ]; then
    echo "  RESULT: FAIL (${#FAILED_SHARDS[@]} shard(s) failed)"
    echo "  Logs: $LOG_DIR"
    echo "  Reports: $LOG_DIR/reports/"
    exit 1
fi

echo "  RESULT: ALL PASSED"
echo "  Reports: $LOG_DIR/reports/"
exit 0

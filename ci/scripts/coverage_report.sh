#!/bin/bash
# Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.

# Coverage staging, validation, aggregation and publication for
# run_parallel_shards.sh. This file is sourced and has no standalone entry point.

COVERAGE_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PYTHON3="${PYTHON3:-python3}"

EXPECTED_COVERAGE_FILES=(
    lcov_libraries_1_3.info
    lcov_libraries_2_3.info
    lcov_libraries_3_3.info
    lcov_libraries_non_material_1_4.info
    lcov_libraries_non_material_2_4.info
    lcov_libraries_non_material_3_4.info
    lcov_libraries_non_material_4_4.info
    lcov_widgets_1_6.info
    lcov_widgets_2_6.info
    lcov_widgets_3_6.info
    lcov_widgets_4_6.info
    lcov_widgets_5_6.info
    lcov_widgets_6_6.info
)

COVERAGE_STATUS="not_run"
COVERAGE_MESSAGE=""
COVERAGE_VALID_COUNT=0
COVERAGE_DA=0
COVERAGE_DA_HIT=0
COVERAGE_BRDA=0
COVERAGE_BRDA_HIT=0
COVERAGE_INIT_RC=1
PUBLISHED_PATHS=()
PUBLISHED_NAMES=()

declare -A INPUT_STATE
declare -A INPUT_STATS

coverage_log() {
    echo "[$(date +%H:%M:%S)] $*"
}

coverage_error() {
    echo "[$(date +%H:%M:%S)] ERROR: $*" >&2
}

sanitize_diagnostic() {
    local text="$1"
    text="${text//$'\r'/ }"
    text="${text//$'\n'/ }"
    printf '%s' "${text:0:500}"
}

write_coverage_status() {
    local next_status="$1"
    local next_message
    next_message="$(sanitize_diagnostic "${2:-}")"
    local status_file="${COVERAGE_STATUS_FILE:-}"
    local temporary_file

    if [ -z "$status_file" ]; then
        coverage_error "Coverage status path is not initialized: $next_message"
        return 1
    fi
    temporary_file="${status_file}.tmp"
    if ! {
        printf 'run_id=%s\n' "${COVERAGE_RUN_ID:-unknown}"
        printf 'source_head=%s\n' "${COVERAGE_SOURCE_HEAD:-unknown}"
        printf 'status=%s\n' "$next_status"
        printf 'message=%s\n' "$next_message"
        printf 'expected_inputs=%s\n' "${#EXPECTED_COVERAGE_FILES[@]}"
        printf 'valid_inputs=%s\n' "$COVERAGE_VALID_COUNT"
        printf 'da=%s\n' "$COVERAGE_DA"
        printf 'da_hit=%s\n' "$COVERAGE_DA_HIT"
        printf 'brda=%s\n' "$COVERAGE_BRDA"
        printf 'brda_hit=%s\n' "$COVERAGE_BRDA_HIT"
    } > "$temporary_file"; then
        rm -f "$temporary_file"
        coverage_error "Cannot write coverage status: $temporary_file"
        return 1
    fi
    if ! mv -f "$temporary_file" "$status_file"; then
        rm -f "$temporary_file"
        coverage_error "Cannot publish coverage status: $status_file"
        return 1
    fi
    return 0
}

write_input_manifest() {
    local temporary_file="$COVERAGE_DIAGNOSTIC_DIR/inputs.txt.tmp"
    local coverage_name
    if ! : > "$temporary_file"; then
        coverage_error "Cannot write coverage input manifest"
        return 1
    fi
    for coverage_name in "${EXPECTED_COVERAGE_FILES[@]}"; do
        if ! printf '%s | %s | %s\n' \
            "$coverage_name" \
            "${INPUT_STATE[$coverage_name]:-missing}" \
            "$(sanitize_diagnostic "${INPUT_STATS[$coverage_name]:-no_data}")" >> "$temporary_file"; then
            rm -f "$temporary_file"
            coverage_error "Cannot append coverage input manifest"
            return 1
        fi
    done
    if ! mv -f "$temporary_file" "$COVERAGE_DIAGNOSTIC_DIR/inputs.txt"; then
        rm -f "$temporary_file"
        coverage_error "Cannot publish coverage input manifest"
        return 1
    fi
    return 0
}

finish_coverage() {
    local next_status="$1"
    local next_message="$2"
    COVERAGE_STATUS="$next_status"
    COVERAGE_MESSAGE="$next_message"

    if ! write_coverage_status "$COVERAGE_STATUS" "$COVERAGE_MESSAGE"; then
        COVERAGE_STATUS="report_failed"
        COVERAGE_MESSAGE="Coverage status write failed: $next_message"
        if [ "${#PUBLISHED_PATHS[@]}" -gt 0 ]; then
            if ! rollback_publish; then
                COVERAGE_MESSAGE="$COVERAGE_MESSAGE; rollback left residual paths"
            else
                COVERAGE_MESSAGE="$COVERAGE_MESSAGE; published files were rolled back"
            fi
        fi
        write_coverage_status "$COVERAGE_STATUS" "$COVERAGE_MESSAGE" || true
    fi

    case "$COVERAGE_STATUS" in
        complete)
            coverage_log "Coverage: COMPLETE - $COVERAGE_MESSAGE"
            ;;
        missing_branch_data)
            coverage_log "WARN: Coverage: MISSING_BRANCH_DATA - $COVERAGE_MESSAGE"
            ;;
        *)
            coverage_error "Coverage: ${COVERAGE_STATUS^^} - $COVERAGE_MESSAGE"
            ;;
    esac
    # User-confirmed compatibility policy: partial/report_failed/missing branch
    # data all preserve the original shard-test result.
    return 0
}

initialize_coverage_run() {
    COVERAGE_RUN_ID="${COVERAGE_RUN_ID:-$(date +%Y%m%d_%H%M%S)_$$}"
    COVERAGE_RUN_DIR="$FLUTTER_ROOT/packages/flutter/coverage/ci_$COVERAGE_RUN_ID"
    COVERAGE_INPUT_DIR="$COVERAGE_RUN_DIR/input"
    COVERAGE_MERGED_LCOV="$COVERAGE_RUN_DIR/merged/lcov.info"
    COVERAGE_HTML_STAGING_DIR="$COVERAGE_RUN_DIR/html"
    COVERAGE_DIAGNOSTIC_DIR="$LOG_DIR/reports/coverage_runs/$COVERAGE_RUN_ID"
    COVERAGE_STATUS_FILE="$COVERAGE_DIAGNOSTIC_DIR/status.txt"
    COVERAGE_PREVIOUS_DIR="$COVERAGE_RUN_DIR/previous_output"
    COVERAGE_FAILED_PUBLISH_DIR="$COVERAGE_RUN_DIR/failed_publish"
    COVERAGE_INIT_RC=1
    COVERAGE_STATUS="report_failed"
    COVERAGE_MESSAGE="Coverage initialization did not complete"

    if [ -z "${LOG_DIR:-}" ]; then
        coverage_error "LOG_DIR is required for coverage initialization"
        return 1
    fi
    if ! COVERAGE_SOURCE_HEAD="$(git -C "$FLUTTER_ROOT" rev-parse HEAD)"; then
        coverage_error "Cannot resolve Flutter source HEAD"
        return 1
    fi
    if ! mkdir -p \
        "$COVERAGE_INPUT_DIR" \
        "$(dirname "$COVERAGE_MERGED_LCOV")" \
        "$COVERAGE_HTML_STAGING_DIR" \
        "$COVERAGE_DIAGNOSTIC_DIR" \
        "$COVERAGE_PREVIOUS_DIR" \
        "$COVERAGE_FAILED_PUBLISH_DIR" \
        "$LOG_DIR/reports"; then
        coverage_error "Cannot initialize coverage staging or diagnostics"
        return 1
    fi

    COVERAGE_VALID_COUNT=0
    COVERAGE_DA=0
    COVERAGE_DA_HIT=0
    COVERAGE_BRDA=0
    COVERAGE_BRDA_HIT=0
    INPUT_STATE=()
    INPUT_STATS=()
    PUBLISHED_PATHS=()
    PUBLISHED_NAMES=()

    if ! write_input_manifest; then
        return 1
    fi
    if ! write_coverage_status "running" "Coverage run initialized"; then
        return 1
    fi

    if [ -e "$FLUTTER_ROOT/packages/flutter/coverage/lcov.info" ] && \
        ! mv "$FLUTTER_ROOT/packages/flutter/coverage/lcov.info" \
            "$COVERAGE_PREVIOUS_DIR/packages_flutter_lcov.info"; then
        coverage_error "Cannot isolate previous packages/flutter LCOV"
        return 1
    fi
    if [ -e "$LOG_DIR/reports/lcov.info" ] && \
        ! mv "$LOG_DIR/reports/lcov.info" "$COVERAGE_PREVIOUS_DIR/archive_lcov.info"; then
        coverage_error "Cannot isolate previous archived LCOV"
        return 1
    fi
    if [ -e "$LOG_DIR/reports/coverage_html" ] && \
        ! mv "$LOG_DIR/reports/coverage_html" "$COVERAGE_PREVIOUS_DIR/coverage_html"; then
        coverage_error "Cannot isolate previous coverage HTML"
        return 1
    fi

    COVERAGE_INIT_RC=0
    COVERAGE_STATUS="running"
    COVERAGE_MESSAGE="Coverage initialization completed"
    return 0
}

ensure_lcov() {
    local apt_log
    if ! command -v lcov >/dev/null 2>&1 || ! command -v genhtml >/dev/null 2>&1; then
        coverage_log "lcov/genhtml not found, attempting installation"
        if ! command -v apt-get >/dev/null 2>&1; then
            coverage_error "apt-get not available; cannot install lcov"
            return 1
        fi
        apt_log="$COVERAGE_DIAGNOSTIC_DIR/apt.log"
        if ! apt-get update -qq > "$apt_log" 2>&1; then
            cat "$apt_log" >&2
            coverage_error "apt-get update failed"
            return 1
        fi
        if ! apt-get install -y lcov >> "$apt_log" 2>&1; then
            cat "$apt_log" >&2
            coverage_error "apt-get install lcov failed"
            return 1
        fi
    fi
    if ! command -v lcov >/dev/null 2>&1 || ! command -v genhtml >/dev/null 2>&1; then
        coverage_error "lcov or genhtml is still unavailable after installation"
        return 1
    fi
    if ! lcov --version > "$COVERAGE_DIAGNOSTIC_DIR/tools.txt" 2>&1 || \
        ! genhtml --version >> "$COVERAGE_DIAGNOSTIC_DIR/tools.txt" 2>&1; then
        coverage_error "Cannot record lcov/genhtml versions"
        return 1
    fi
    return 0
}

parse_coverage_stats() {
    local line key value
    STATS_SF=""
    STATS_END_OF_RECORD=""
    STATS_DA=""
    STATS_DA_HIT=""
    STATS_BRDA=""
    STATS_BRDA_HIT=""
    while IFS='=' read -r key value; do
        case "$key" in
            sf|end_of_record|da|da_hit|brda|brda_hit)
                if [[ ! "$value" =~ ^[0-9]+$ ]]; then
                    return 1
                fi
                printf -v "STATS_${key^^}" '%s' "$value"
                ;;
            *)
                return 1
                ;;
        esac
    done <<< "$1"
    [ -n "$STATS_SF" ] && [ -n "$STATS_END_OF_RECORD" ] && \
        [ -n "$STATS_DA" ] && [ -n "$STATS_DA_HIT" ] && \
        [ -n "$STATS_BRDA" ] && [ -n "$STATS_BRDA_HIT" ]
}

run_coverage_validator() {
    local coverage_file="$1"
    local output
    local rc
    output="$("$PYTHON3" "$COVERAGE_SCRIPT_DIR/check_coverage.py" "$coverage_file" --format shell 2>&1)"
    rc=$?
    VALIDATOR_OUTPUT="$output"
    VALIDATOR_RC="$rc"
    if [ "$rc" -eq 0 ]; then
        parse_coverage_stats "$output"
        return $?
    fi
    return "$rc"
}

publish_file() {
    local source_file="$1"
    local destination="$2"
    local public_name="$3"
    local temporary_file="${destination}.tmp-${COVERAGE_RUN_ID}"

    if ! mkdir -p "$(dirname "$destination")"; then
        coverage_error "Cannot create publish directory for $destination"
        return 1
    fi
    if ! cp "$source_file" "$temporary_file"; then
        rm -f "$temporary_file"
        coverage_error "Cannot stage published file: $destination"
        return 1
    fi
    if ! mv -f "$temporary_file" "$destination"; then
        rm -f "$temporary_file"
        coverage_error "Cannot publish file: $destination"
        return 1
    fi
    PUBLISHED_PATHS+=("$destination")
    PUBLISHED_NAMES+=("$public_name")
    return 0
}

publish_directory() {
    local source_dir="$1"
    local destination="$2"
    local public_name="$3"
    local temporary_dir="${destination}.tmp-${COVERAGE_RUN_ID}"

    if ! mkdir -p "$temporary_dir"; then
        coverage_error "Cannot create temporary HTML publish directory"
        return 1
    fi
    if ! cp -R "$source_dir/." "$temporary_dir/"; then
        rm -rf "$temporary_dir"
        coverage_error "Cannot stage published HTML directory"
        return 1
    fi
    if ! mv "$temporary_dir" "$destination"; then
        rm -rf "$temporary_dir"
        coverage_error "Cannot publish HTML directory: $destination"
        return 1
    fi
    PUBLISHED_PATHS+=("$destination")
    PUBLISHED_NAMES+=("$public_name")
    return 0
}

rollback_publish() {
    local rollback_rc=0
    local index path public_name target
    for ((index=${#PUBLISHED_PATHS[@]} - 1; index >= 0; index--)); do
        path="${PUBLISHED_PATHS[$index]}"
        public_name="${PUBLISHED_NAMES[$index]}"
        target="$COVERAGE_FAILED_PUBLISH_DIR/$public_name"
        if [ -e "$path" ] && ! mv "$path" "$target"; then
            coverage_error "Cannot roll back published path: $path"
            rollback_rc=1
        fi
    done
    PUBLISHED_PATHS=()
    PUBLISHED_NAMES=()
    return "$rollback_rc"
}

publish_coverage_report() {
    local next_status="$1"
    local publish_rc=0
    PUBLISHED_PATHS=()
    PUBLISHED_NAMES=()

    if ! publish_file \
        "$COVERAGE_MERGED_LCOV" \
        "$FLUTTER_ROOT/packages/flutter/coverage/lcov.info" \
        packages_flutter_lcov.info; then
        publish_rc=1
    elif ! publish_file \
        "$COVERAGE_MERGED_LCOV" \
        "$LOG_DIR/reports/lcov.info" \
        archive_lcov.info; then
        publish_rc=1
    elif ! publish_directory \
        "$COVERAGE_HTML_STAGING_DIR" \
        "$LOG_DIR/reports/coverage_html" \
        coverage_html; then
        publish_rc=1
    fi

    if [ "$publish_rc" -ne 0 ]; then
        if ! rollback_publish; then
            finish_coverage report_failed "Publish failed and rollback left residual paths"
            return 0
        fi
        finish_coverage report_failed "Publish failed; all new published paths were rolled back"
        return 0
    fi

    if ! write_coverage_status "$next_status" "Coverage report published"; then
        if ! rollback_publish; then
            finish_coverage report_failed "Status write failed and rollback left residual paths"
            return 0
        fi
        finish_coverage report_failed "Status write failed; published files were rolled back"
        return 0
    fi
    return 0
}

run_coverage_report() {
    local coverage_name coverage_file
    local validator_rc
    local lcov_args=()
    local merge_log html_log branch_arg lcov_help
    if [ "$COVERAGE_INIT_RC" -ne 0 ]; then
        finish_coverage report_failed "Coverage initialization failed; report generation skipped"
        return 0
    fi

    COVERAGE_VALID_COUNT=0
    local COVERAGE_INPUT_BRDA=0
    INPUT_STATE=()
    INPUT_STATS=()
    for coverage_name in "${EXPECTED_COVERAGE_FILES[@]}"; do
        coverage_file="$COVERAGE_INPUT_DIR/$coverage_name"
        if [ ! -f "$coverage_file" ]; then
            INPUT_STATE[$coverage_name]=missing
            continue
        fi
        if [ ! -s "$coverage_file" ]; then
            INPUT_STATE[$coverage_name]=empty
            continue
        fi
        run_coverage_validator "$coverage_file"
        validator_rc=$?
        if [ "$validator_rc" -eq 0 ]; then
            INPUT_STATE[$coverage_name]=valid
            INPUT_STATS[$coverage_name]="DA=${STATS_DA_HIT}/${STATS_DA};BRDA=${STATS_BRDA_HIT}/${STATS_BRDA}"
            COVERAGE_VALID_COUNT=$((COVERAGE_VALID_COUNT + 1))
            COVERAGE_INPUT_BRDA=$((COVERAGE_INPUT_BRDA + STATS_BRDA))
            lcov_args+=(--add-tracefile "$coverage_file")
        elif [ "$validator_rc" -eq 2 ]; then
            INPUT_STATE[$coverage_name]=invalid
            INPUT_STATS[$coverage_name]="$VALIDATOR_OUTPUT"
        else
            finish_coverage report_failed "Coverage validator failed for $coverage_name (rc=$validator_rc): $VALIDATOR_OUTPUT"
            return 0
        fi
    done

    if ! write_input_manifest; then
        finish_coverage report_failed "Cannot write coverage input manifest"
        return 0
    fi
    if [ "$COVERAGE_VALID_COUNT" -eq 0 ]; then
        finish_coverage partial "No valid coverage inputs; lcov/genhtml skipped"
        return 0
    fi
    if ! ensure_lcov; then
        finish_coverage report_failed "Cannot prepare lcov/genhtml"
        return 0
    fi
    if [ "$COVERAGE_INPUT_BRDA" -gt 0 ]; then
        # lcov drops branch records during aggregation unless explicitly enabled.
        # lcov 1.14 supports the lcov_branch_coverage rc key but rejects the newer flag.
        if ! lcov_help="$(lcov --help 2>&1)"; then
            finish_coverage report_failed "Cannot query lcov capabilities: $lcov_help"
            return 0
        fi
        if grep -q -- '--branch-coverage' <<< "$lcov_help"; then
            lcov_args+=(--branch-coverage)
            coverage_log "Coverage: using lcov --branch-coverage for aggregation"
        else
            lcov_args+=(--rc lcov_branch_coverage=1)
            coverage_log "Coverage: using legacy lcov --rc lcov_branch_coverage=1 for aggregation"
        fi
    fi

    merge_log="$COVERAGE_DIAGNOSTIC_DIR/merge.log"
    if ! lcov "${lcov_args[@]}" --output-file "$COVERAGE_MERGED_LCOV" > "$merge_log" 2>&1; then
        cat "$merge_log" >&2
        finish_coverage report_failed "lcov merge failed"
        return 0
    fi
    run_coverage_validator "$COVERAGE_MERGED_LCOV"
    validator_rc=$?
    if [ "$validator_rc" -ne 0 ]; then
        finish_coverage report_failed "Merged LCOV validation failed (rc=$validator_rc): $VALIDATOR_OUTPUT"
        return 0
    fi
    COVERAGE_DA="$STATS_DA"
    COVERAGE_DA_HIT="$STATS_DA_HIT"
    COVERAGE_BRDA="$STATS_BRDA"
    COVERAGE_BRDA_HIT="$STATS_BRDA_HIT"
    if [ "$COVERAGE_INPUT_BRDA" -gt 0 ] && [ "$COVERAGE_BRDA" -eq 0 ]; then
        finish_coverage report_failed "Input BRDA was lost during lcov merge"
        return 0
    fi

    if [ "$COVERAGE_VALID_COUNT" -ne "${#EXPECTED_COVERAGE_FILES[@]}" ]; then
        finish_coverage partial "Coverage inputs are missing or invalid: valid=$COVERAGE_VALID_COUNT/${#EXPECTED_COVERAGE_FILES[@]}"
        return 0
    fi

    if [ "$COVERAGE_BRDA" -gt 0 ]; then
        COVERAGE_STATUS=complete
        branch_arg=--branch-coverage
    else
        COVERAGE_STATUS=missing_branch_data
        branch_arg=--no-branch-coverage
    fi

    html_log="$COVERAGE_DIAGNOSTIC_DIR/genhtml.log"
    if ! genhtml "$COVERAGE_MERGED_LCOV" -o "$COVERAGE_HTML_STAGING_DIR" \
        "$branch_arg" --ignore-errors source --no-source > "$html_log" 2>&1; then
        cat "$html_log" >&2
        finish_coverage report_failed "genhtml failed"
        return 0
    fi
    if [ ! -s "$COVERAGE_HTML_STAGING_DIR/index.html" ]; then
        finish_coverage report_failed "genhtml did not produce index.html"
        return 0
    fi
    if [ "$COVERAGE_BRDA" -gt 0 ] && ! grep -q 'Branches:' "$COVERAGE_HTML_STAGING_DIR/index.html"; then
        finish_coverage report_failed "BRDA exists but HTML has no Branches summary"
        return 0
    fi

    if ! publish_coverage_report "$COVERAGE_STATUS"; then
        return 0
    fi
    if [ "$COVERAGE_STATUS" = report_failed ]; then
        return 0
    fi
    if [ "$COVERAGE_STATUS" = complete ]; then
        finish_coverage complete "DA and BRDA report generated and published"
        return 0
    fi
    finish_coverage missing_branch_data "DA report generated and published without BRDA"
    return 0
}

#!/bin/bash
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

prepare_cipd() {
    WORK_DIR=$(pwd)
    PROJECT_DIR="$WORK_DIR/third_party"
    CIPD_CACHE_DIR=${CIPD_CACHE_DIR:-/home/tools/cipd_cache}

    if [[ ! -d "$CIPD_CACHE_DIR" ]]; then
        echo "[ERROR] CIPD cache directory does not exist: $CIPD_CACHE_DIR" >&2
        exit 1
    fi

    if [[ ! -d "$CIPD_CACHE_DIR/instances" ]]; then
        echo "[ERROR] instances directory does not exist in $CIPD_CACHE_DIR" >&2
        exit 1
    fi

    # Clear the state database first: the background touch launched below must
    # not enumerate state.db, or it would recreate an empty one after the rm.
    log_info "Clearing CIPD state database"
    local state_db="$CIPD_CACHE_DIR/instances/state.db"
    if [[ -f "$state_db" ]]; then
        run_cmd "rm $state_db"
    fi

    # Touch is pure mtime keep-alive for the next build (takes minutes on
    # network storage), so run it in the background without blocking the pipeline.
    # touch -c: skip files that vanish mid-run instead of recreating them.
    # The result (exit status + finish time) is logged into Archive/out so the
    # completion evidence lands in the uploaded artifact tarball, since the
    # background process outlives the job log.
    log_info "Refreshing CIPD cache timestamps"
    mkdir -p "${WORK_DIR}/Archive/out"
    local touch_log="${WORK_DIR}/Archive/out/cipd_cache_touch.log"
    echo "$ find $CIPD_CACHE_DIR -type f -exec touch -c {} +"
    nohup bash -c "{ find $CIPD_CACHE_DIR -type f -exec touch -c {} + && echo TOUCH_OK || echo TOUCH_FAIL; date '+%F %T'; } >'$touch_log' 2>&1" >/dev/null 2>&1 &
    log_info "Touch running in background (PID: $!), log: $touch_log"

    if [[ ! -d "$PROJECT_DIR/cipd" ]]; then
        log_warn "CIPD directory does not exist, skipping"
        exit 0
    fi

    cd "$PROJECT_DIR/cipd" || {
        log_error "Failed to cd to cipd directory"
        exit 1
    }

    run_cmd "git branch -a"
    run_cmd "git checkout main"
    run_cmd "git reset --hard origin/main"
    run_cmd "git pull --rebase"
    run_cmd "patchcipd"

    log_info "CIPD instances statistics"
    run_cmd "ls -al $CIPD_CACHE_DIR/instances"
    local cipd_count=$(ls -1A "$CIPD_CACHE_DIR/instances" | wc -l)
    log_info "Total CIPD instances: $cipd_count"
}

prepare_cipd

#!/usr/bin/env python3
# Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.

"""Validate an LCOV tracefile and report DA/BRDA coverage statistics."""

import argparse
import sys
from pathlib import Path
from typing import Dict, Tuple


IGNORED_RECORD_PREFIXES = ('FN:', 'FNDA:', 'FNF:', 'FNH:', 'BRF:', 'BRH:', 'LF:', 'LH:')


def read_coverage(lcov_file: Path) -> Dict[str, int]:
    """Return source, line and branch statistics from a valid LCOV tracefile."""
    line_hits: Dict[Tuple[str, int], int] = {}
    branch_hits: Dict[Tuple[str, int, int, int], int] = {}
    source_file = None
    source_has_da = False
    sf_count = 0
    end_of_record_count = 0

    with lcov_file.open('r', encoding='utf-8') as stream:
        for input_line_number, raw_line in enumerate(stream, start=1):
            line = raw_line.strip()
            if not line:
                continue
            if line.startswith('TN:'):
                if source_file is not None:
                    raise ValueError(f'TN record inside SF record at line {input_line_number}')
                continue
            if line.startswith('SF:'):
                if source_file is not None:
                    raise ValueError(f'Overlapping SF record at line {input_line_number}')
                source_file = line[3:]
                if not source_file:
                    raise ValueError(f'Empty SF record at line {input_line_number}')
                source_has_da = False
                sf_count += 1
                continue
            if line == 'end_of_record':
                if source_file is None:
                    raise ValueError(f'Unexpected end_of_record at line {input_line_number}')
                if not source_has_da:
                    raise ValueError(f'No DA records for {source_file} at line {input_line_number}')
                source_file = None
                end_of_record_count += 1
                continue
            if line.startswith('DA:'):
                if source_file is None:
                    raise ValueError(f'DA record before SF at line {input_line_number}')
                fields = line[3:].split(',')
                if len(fields) not in (2, 3):
                    raise ValueError(f'Invalid DA record at line {input_line_number}')
                try:
                    source_line = int(fields[0])
                    hit_count = int(fields[1])
                except ValueError as error:
                    raise ValueError(f'Invalid DA record at line {input_line_number}') from error
                if source_line < 1 or hit_count < 0:
                    raise ValueError(f'Invalid DA record at line {input_line_number}')
                key = (source_file, source_line)
                line_hits[key] = max(line_hits.get(key, 0), hit_count)
                source_has_da = True
                continue
            if line.startswith('BRDA:'):
                if source_file is None:
                    raise ValueError(f'BRDA record before SF at line {input_line_number}')
                fields = line[5:].split(',')
                if len(fields) != 4:
                    raise ValueError(f'Invalid BRDA record at line {input_line_number}')
                try:
                    source_line = int(fields[0])
                    block = int(fields[1])
                    branch = int(fields[2])
                    taken = -1 if fields[3] == '-' else int(fields[3])
                except ValueError as error:
                    raise ValueError(f'Invalid BRDA record at line {input_line_number}') from error
                if source_line < 1 or block < 0 or branch < 0 or taken < -1:
                    raise ValueError(f'Invalid BRDA record at line {input_line_number}')
                key = (source_file, source_line, block, branch)
                branch_hits[key] = max(branch_hits.get(key, -1), taken)
                continue
            if line.startswith(IGNORED_RECORD_PREFIXES):
                if source_file is None:
                    raise ValueError(f'Record before SF at line {input_line_number}')
                continue
            snippet = line[:120] + ('...' if len(line) > 120 else '')
            raise ValueError(f'Unrecognized LCOV record at line {input_line_number}: {snippet}')

    if source_file is not None:
        raise ValueError(f'Missing end_of_record for {source_file}')
    if not line_hits:
        raise ValueError('No DA line coverage records found')
    if sf_count == 0 or end_of_record_count != sf_count:
        raise ValueError('Mismatched SF and end_of_record records')

    return {
        'sf': sf_count,
        'end_of_record': end_of_record_count,
        'da': len(line_hits),
        'da_hit': sum(hit_count > 0 for hit_count in line_hits.values()),
        'brda': len(branch_hits),
        'brda_hit': sum(taken > 0 for taken in branch_hits.values()),
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('lcov_file', type=Path, help='LCOV tracefile to validate')
    parser.add_argument('--format', choices=('text', 'shell'), default='text', help='Output format')
    args = parser.parse_args()

    try:
        stats = read_coverage(args.lcov_file)
    except (OSError, ValueError) as error:
        print(f'[ERROR] Coverage validation: {error}')
        return 2

    if args.format == 'shell':
        for key in ('sf', 'end_of_record', 'da', 'da_hit', 'brda', 'brda_hit'):
            print(f'{key}={stats[key]}')
    else:
        da_percent = stats['da_hit'] * 100.0 / stats['da']
        print(
            f"Coverage validation: PASS (SF={stats['sf']}, "
            f"DA={stats['da_hit']}/{stats['da']} [{da_percent:.2f}%], "
            f"BRDA={stats['brda_hit']}/{stats['brda']})"
        )
    return 0


if __name__ == '__main__':
    sys.exit(main())

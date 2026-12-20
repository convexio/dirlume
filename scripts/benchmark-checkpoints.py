#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Isolate durable checkpoint cost on owned synthetic native observations; no host scan."""
import argparse
import hashlib
import json
from pathlib import Path
import platform
import statistics
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--entries', type=int, default=1000000)
    parser.add_argument('--rounds', type=int, default=3)
    parser.add_argument('--baseline-ref', default='0fb0988')
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    assert 2 <= args.entries <= 12000000 and 1 <= args.rounds <= 7
    repo = Path(__file__).resolve().parents[1]
    args.output.parent.mkdir(parents=True, exist_ok=True)
    runs = []
    with tempfile.TemporaryDirectory(prefix='checkpoint-benchmark-', dir=repo/'.build') as temporary:
        root = Path(temporary)
        baseline = root/'baseline'; baseline.mkdir()
        archive = subprocess.check_output(['git', 'archive', args.baseline_ref, 'Sources/NativeIndex'], cwd=repo)
        subprocess.run(['tar','-x','-C',str(baseline)], input=archive, check=True)
        binaries = {}
        for name, native in [('before', baseline/'Sources/NativeIndex'), ('after', repo/'Sources/NativeIndex')]:
            binary = root/name
            legacy = ['-DDL_CHECKPOINT_LEGACY_WRITER'] if name == 'before' else []
            subprocess.run(['xcrun','clang','-O2','-DDL_CHECKPOINT_BENCHMARK_ONLY',*legacy,'-I',str(native/'include'),'-I',str(native),str(repo/'Tests/NativeIndexSafety/checkpoint-format.c'),*map(str,sorted(native.glob('*.c'))),'-lsqlite3','-o',str(binary)], check=True, capture_output=True)
            binaries[name] = binary
        for roundno in range(args.rounds):
            for name in (['before','after'] if roundno % 2 == 0 else ['after','before']):
                result = subprocess.run([str(binaries[name]),str(root),str(args.entries)], capture_output=True, text=True, check=True, timeout=180)
                run = dict(json.loads(result.stdout), program=name, round=roundno+1)
                runs.append(run)
                print(json.dumps(run), flush=True)
    report = {'platform':platform.platform(),'baselineRef':args.baseline_ref,'entries':args.entries,'runs':runs,
              'medianSeconds':{n:statistics.median(r['seconds'] for r in runs if r['program']==n) for n in ['before','after']},
              'bytesPerCheckpoint':{n:next(r['bytes'] for r in runs if r['program']==n) for n in ['before','after']},
              'scope':'Isolated checkpoint with synthesized native records and names, warm local filesystem, no metadata enumeration or final recovery indexing. Baseline rebuilds browse indexes; current measures the whole-observation compatibility helper. Production incremental journal costs are measured by benchmark-storage.py. Timings include hashing, writes, fsync and atomic publication.',
              'sourceSHA256':{str(p.relative_to(repo)):hashlib.sha256(p.read_bytes()).hexdigest() for p in [repo/'Tests/NativeIndexSafety/checkpoint-format.c',*(repo/'Sources/NativeIndex').rglob('*')] if p.is_file()}}
    args.output.write_text(json.dumps(report,indent=2)+'\n')
    print(json.dumps({'medianSeconds':report['medianSeconds'],'bytesPerCheckpoint':report['bytesPerCheckpoint']}))


if __name__ == '__main__':
    main()

#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Compare owned native observation storage, checkpoint IO, final indexes and reader memory."""
import argparse
import hashlib
import json
from pathlib import Path
import platform
import re
import statistics
import subprocess
import tempfile
import time


def sha256(path):
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--entries', type=int, default=1000000)
    parser.add_argument('--rounds', type=int, default=3)
    parser.add_argument('--baseline-ref', default='63dd2f8')
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    assert 2 <= args.entries <= 12000000 and 1 <= args.rounds <= 7
    repo = Path(__file__).resolve().parents[1]
    args.output.parent.mkdir(parents=True, exist_ok=True)
    runs = []
    with tempfile.TemporaryDirectory(prefix='storage-benchmark-', dir=repo/'.build') as temporary:
        root = Path(temporary); old = root/'baseline'; old.mkdir()
        archive = subprocess.check_output(['git', 'archive', args.baseline_ref, 'Sources/NativeIndex'], cwd=repo)
        subprocess.run(['tar','-x','-C',str(old)], input=archive, check=True)
        binaries = {}
        for name, native in [('before',old/'Sources/NativeIndex'),('after',repo/'Sources/NativeIndex')]:
            binary = root/name
            subprocess.run(['xcrun','clang','-O2',*(['-DFILE_BACKED'] if name=='after' else []),'-I',str(native/'include'),'-I',str(native),str(repo/'Tests/NativeIndexSafety/storage-benchmark.c'),*map(str,sorted(native.glob('*.c'))),'-lsqlite3','-o',str(binary)],capture_output=True,check=True)
            binaries[name] = binary
        expected = None
        for roundno in range(args.rounds):
            for name in (['before','after'] if roundno % 2==0 else ['after','before']):
                destination = root/(name+'.dls'); started=time.monotonic()
                result = subprocess.run(['/usr/bin/time','-l',str(binaries[name]),str(destination),str(args.entries)],capture_output=True,text=True,check=True,timeout=300)
                row = json.loads(result.stdout); row.update(program=name,round=roundno+1,wallSeconds=time.monotonic()-started)
                row['peakResidentBytes'] = int(re.search(r'(\d+)\s+maximum resident set size',result.stderr)[1])
                row['snapshotSHA256'] = sha256(destination)
                if expected is None: expected=row['snapshotSHA256']
                assert row['snapshotSHA256']==expected, 'Final v2 observations/aggregates/browse indexes must be byte-identical'
                runs.append(row); print(json.dumps(row),flush=True)
                for path in root.glob(name+'.dls*'): path.unlink()
    report={'platform':platform.platform(),'baselineRef':args.baseline_ref,'entries':args.entries,'runs':runs,
            'medianWallSeconds':{n:statistics.median(r['wallSeconds'] for r in runs if r['program']==n) for n in binaries},
            'medianPeakResidentBytes':{n:statistics.median(r['peakResidentBytes'] for r in runs if r['program']==n) for n in binaries},
            'identicalFinalSnapshots':True,'scope':'Owned synthetic native observations with varied sizes, raw reverse name order and hard links; four increasing checkpoints, deterministic final aggregation/indexing/publication and full validation/reopen. No filesystem metadata enumeration, host contents, UI or cold-cache claim.',
            'sourceSHA256':{str(p.relative_to(repo)):sha256(p) for p in [repo/'scripts/benchmark-storage.py',repo/'Tests/NativeIndexSafety/storage-benchmark.c',*(repo/'Sources/NativeIndex').rglob('*')] if p.is_file()}}
    args.output.write_text(json.dumps(report,indent=2)+'\n');print(json.dumps({k:report[k] for k in ['medianWallSeconds','medianPeakResidentBytes']}))


if __name__=='__main__': main()

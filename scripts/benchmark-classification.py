#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Compare full indexed classification on an owned stable directory corpus."""
import argparse
import hashlib
import json
from pathlib import Path
import platform
import sqlite3
import statistics
import subprocess
import tempfile
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--binary', type=Path, default=Path('.build/app/out/Products/Release/dirlume-cli'))
    parser.add_argument('--baseline-binary', type=Path, required=True)
    parser.add_argument('--directories', type=int, default=20000)
    parser.add_argument('--projects', type=int, default=100)
    parser.add_argument('--rounds', type=int, default=3)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    assert 1 <= args.directories <= 100000 and 1 <= args.projects <= 500 and 1 <= args.rounds <= 7
    binaries = {'before':args.baseline_binary.resolve(strict=True),'after':args.binary.resolve(strict=True)}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    runs = []
    with tempfile.TemporaryDirectory(prefix='classification-benchmark-', dir=Path('.build').resolve()) as temporary:
        root = Path(temporary); data = root/'data'; data.mkdir()
        for n in range(args.directories):
            (data/('ordinary-%06d'%n)).mkdir()
        expected = set()
        for n in range(args.projects):
            for valid in [True,False]:
                project = data/(('valid-' if valid else 'invalid-')+str(n)); project.mkdir()
                (project/'package.json').write_text('{}' if valid else 'invalid')
                dependencies = project/'node_modules'; dependencies.mkdir()
                (dependencies/'.package-lock.json').write_text('{}')
                if valid: expected.add(str(dependencies))
        database = root/'state/index.sqlite'
        subprocess.run([str(binaries['after']),'scan','--database',str(database),str(data)],capture_output=True,check=True,timeout=60)
        canonical = None
        for roundno in range(args.rounds):
            for name in (['before','after'] if roundno % 2 == 0 else ['after','before']):
                started = time.monotonic()
                result = subprocess.run([str(binaries[name]),'classify','--database',str(database),'--no-discovery','--jsonl'],capture_output=True,text=True,check=True,timeout=180)
                elapsed = time.monotonic()-started
                rows = [json.loads(line) for line in result.stdout.splitlines()]
                positives = {r['path']:r['classifications'] for r in rows if 'path' in r}
                assert set(positives)==expected
                if canonical is None: canonical=positives
                assert positives==canonical
                with sqlite3.connect(database) as connection:
                    classified, = connection.execute("SELECT count(*) FROM analyses WHERE kind='classification'").fetchone()
                assert classified==1+args.directories+4*args.projects
                run = {'program':name,'round':roundno+1,'seconds':elapsed,'summary':rows[-1],'persistedDirectoryResults':classified}
                runs.append(run); print(json.dumps(run),flush=True)
    report={'platform':platform.platform(),'fixture':{'ordinaryDirectories':args.directories,'validProjects':args.projects,'malformedNearestProjects':args.projects},'runs':runs,
            'medianSeconds':{n:statistics.median(r['seconds'] for r in runs if r['program']==n) for n in binaries},
            'identicalPositiveEvidence':True,'unknownResultsPreserved':True,'binarySHA256':{n:hashlib.sha256(p.read_bytes()).hexdigest() for n,p in binaries.items()},
            'scope':'Owned stable warm indexed corpus; includes SQLite reads, bounded contextual classification, fresh candidate metadata, persisted unknown/matching results and JSON output. No producer command, host cache mutation or cold-cache/full-home accuracy claim.'}
    args.output.write_text(json.dumps(report,indent=2)+'\n');print(json.dumps({'medianSeconds':report['medianSeconds']}))


if __name__ == '__main__':
    main()

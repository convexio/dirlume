# First-wave filesystem continuation

This harness measures case-sensitive APFS and journaled HFS+ on disposable disk images and records two ExFAT creation attempts. It compares the mounted APFS device with the device holding its backing image.

Dirlume's backup audit covers only Time Machine exclusions. `convexio/seponio` exclusively owns and tests restic backup behavior.

## Verify the archived measurements

Run `python3 spikes/first-wave-continuations/verify.py` with Python 3. This checks the retained filesystem observations and manifest without mounting images.

The [result record](../../docs/spikes/first-wave-continuations.md) describes the original macOS run. The archive retains its collector hash as `originalRunnerSHA256`. The manifest binds the current scripts to the retained filesystem evidence.

## Collect new measurements

Run as an ordinary user on Apple silicon with macOS 27 and Xcode. These commands replace the archived observations and manifest.

~~~sh
python3 spikes/first-wave-continuations/run.py
python3 spikes/first-wave-continuations/verify.py --record-manifest
python3 spikes/first-wave-continuations/verify.py
~~~

Use `run.py --output PATH` to collect a separate file. The runner creates 256 MiB images under the ignored `.work` directory, attaches only those images, and removes them after detaching. If a detach fails, the runner retains the work area.

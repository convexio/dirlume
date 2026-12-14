# First-wave filesystem and mount-boundary continuations

This bounded harness measures case-sensitive APFS and journaled HFS+ on separately created disk images, records bounded ExFAT creation attempts, and tests restic against an actual mounted filesystem beneath a disposable source root.

Run as an ordinary user on macOS 27 with Xcode and installed restic 0.19.1:

~~~sh
python3 spikes/first-wave-continuations/run.py
python3 spikes/first-wave-continuations/verify.py --record-manifest
python3 spikes/first-wave-continuations/verify.py
~~~

Use run.py --output to collect a separate evidence file. The runner creates new 256 MiB images below ignored .work directories, attaches only those images, detaches them and removes their data. A failed detach retains the work area rather than deleting an attached image.

The restic repository is newly initialized without a password as a local test oracle. The process environment is allowlisted, preserving the existing HOME unchanged when present and excluding inherited RESTIC configuration or credentials. An explicit owned --cache-dir contains restic cache writes. Test backup creation is confined to the harness.

System-generated volume metadata directories are explicitly excluded from the restic fixture, leaving host.txt and mounted/inside.txt as the exact regular-file oracle. The three cases compare ordinary traversal, --one-file-system, and explicit inclusion of both source roots.

Evidence files retain synthetic names, UTF-8 filename bytes, capability/error/size observations and sanitized command outcomes. Personal paths, destination values and credentials are excluded. Source and artifact hashes bind the retained run.

The [result record](../../docs/spikes/first-wave-continuations.md) explains resolved questions and remaining gaps. These measurements do not establish provider behavior, other restic versions, all filesystem capabilities or backup destination independence.

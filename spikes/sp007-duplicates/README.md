# Exact duplicate content probe

This Swift/Python experiment uses only newly created disposable fixtures. Run from the repository root on macOS 27 as a non-root user:

~~~sh
python3 spikes/sp007-duplicates/run.py
python3 spikes/sp007-duplicates/verify.py
~~~

The native reader streams data and resource forks with a 64 KiB buffer and a versioned, length-delimited SHA-256 envelope. The Python oracle independently constructs expected digests. It also injects data/resource changes during a read and compares hard links, clones, sparse representations, metadata differences, and a synthetic inline-zlib decmpfs fixture.

The compression fixture follows the public XNU header layout and libarchive's type-3 storage definition. It is created solely inside the disposable root, verified through normal OS readback, and removed. No private framework or system compression setting is invoked.

Retained evidence is in evidence/results.json, with executed-source hashes. Generated files and binaries are ignored. Use --output for a separate repeat record.

The prototype's resource-fork stream is limited to UInt32 offsets. Larger forks remain unsupported rather than being truncated. Actual file-provider placeholders, different owners, other compression storage forms, network filesystems and full action safety remain distinct validation work. A matching content digest does not make metadata or copies interchangeable.

See [SP-007 results](../../docs/spikes/007-duplicate-content-results.md).
